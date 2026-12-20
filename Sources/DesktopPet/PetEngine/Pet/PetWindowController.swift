import AppKit
import QuartzCore
import SpriteKit

// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
// Local changes: sizes and roaming read from `PetPreferences`, frame rate follows what the pet is
// doing, and it can be resized by gesture and hidden.
@MainActor
public final class PetWindowController: NSObject, NSWindowDelegate {
    public var onPrimaryClick: (() -> Void)?
    public var onDoubleClick: (() -> Void)?
    public var menuProvider: (() -> NSMenu?)?
    public var onMove: ((NSRect) -> Void)?

    /// The sizes offered in the menu, as multiples of the normal size.
    public static let scales: [CGFloat] = [0.75, 1, 1.25, 1.5]
    /// Full frame rate, for walking, bouncing and dragging.
    public static let activeFrameRate: Int = 60
    /// Enough for breathing, blinking and slow swaying, at about half the cost.
    public static let restingFrameRate: Int = 30

    public let window: PetWindow
    public let scene: PetScene
    public let preferences: PetPreferences
    private let spriteView: PetSpriteView
    private var homeOrigin: CGPoint
    private var roamTimer: Timer?
    private var isRoaming = false
    private var isReturningHome = false
    private var isPerformingActivity = false
    private var activitiesRemaining = 0
    private var roamingPaused = false
    private var isHidden = false
    private var displayLink: CADisplayLink?
    private var roamTarget: CGPoint?
    private var roamPosition: CGPoint?
    private var roamVelocity = CGVector.zero
    private var lastRoamUpdateTime: TimeInterval?
    private var frameRateResetTask: DispatchWorkItem?
    /// The frame rate SpriteKit and the display link are running at right now.
    public private(set) var framesPerSecond = PetWindowController.activeFrameRate

    public var isRoamingEnabled: Bool { preferences.roamingEnabled }

    /// How much bigger than normal the pet is drawn. Starts at the size the user last chose.
    public private(set) var scale: CGFloat

    private static func contentSize(for scale: CGFloat) -> CGSize {
        CGSize(width: PetWindow.contentSize.width * scale, height: PetWindow.contentSize.height * scale)
    }

    public init(character: PetCharacter, preferences: PetPreferences? = nil) throws {
        self.preferences = preferences ?? .shared
        scale = CGFloat(self.preferences.scale)
        let size = Self.contentSize(for: scale)
        scene = PetScene(size: size)
        spriteView = PetSpriteView(frame: NSRect(origin: .zero, size: size))
        spriteView.allowsTransparency = true
        spriteView.ignoresSiblingOrder = true
        spriteView.preferredFramesPerSecond = Self.activeFrameRate
        spriteView.presentScene(scene)

        let origin = Self.restoredOrigin(size: size)
        homeOrigin = origin
        window = PetWindow(contentView: spriteView, origin: origin, size: size)
        super.init()
        window.delegate = self
        applyAlwaysOnTop()

        // Feedback comes on the press. Waiting for mouse-up and then for the double-click
        // interval (upstream's way of telling a click from a double-click) felt like a lag of half a second.
        spriteView.onPress = { [weak self] in
            guard let self else { return }
            self.scene.playClickReaction()
            if self.preferences.clickSound { NSSound(named: NSSound.Name("Pop"))?.play() }
            self.requestActiveFrameRate(for: 0.6)
        }
        spriteView.onPrimaryClick = { [weak self] in self?.onPrimaryClick?() }
        spriteView.onDoubleClick = { [weak self] in
            self?.scene.playClickReaction()
            self?.onDoubleClick?()
        }
        spriteView.menuProvider = { [weak self] in self?.menuProvider?() }
        spriteView.onDragBegan = { [weak self] in self?.beginUserDrag() }
        spriteView.onDragEnded = { [weak self] in self?.endUserDrag() }
        spriteView.onScale = { [weak self] factor in
            self?.setScale((self?.scale ?? 1) * factor)
        }
        spriteView.onPointerDownChanged = { [weak self] _ in self?.updateFrameRate() }
        scene.onVisualStateChange = { [weak self] _ in self?.updateFrameRate() }

        let displayLink = window.displayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
        displayLink.preferredFrameRateRange = Self.frameRateRange(Self.activeFrameRate)
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink

        self.preferences.observe { [weak self] key in self?.preferenceChanged(key) }
        try scene.apply(character: character)
        // The colour has to be applied explicitly: loading a pack always starts from the artwork itself.
        scene.setBodyColor(self.preferences.bodyColor)
        scene.setOpacity(self.preferences.opacity)
    }

    public func show() {
        isHidden = false
        spriteView.isPaused = false
        displayLink?.isPaused = false
        window.orderFrontRegardless()
        scheduleRoam(after: 2.5)
    }

    public func hide() {
        cancelRoaming()
        isHidden = true
        window.orderOut(nil)
        // Nothing is on screen, so there is nothing to draw or to watch for.
        spriteView.isPaused = true
        displayLink?.isPaused = true
    }

    // MARK: - Size

    /// Sets the pet's size as a multiple of the normal size. Growing and shrinking happen around
    /// its feet, so it stays where it is.
    public func setScale(_ requested: CGFloat) {
        // The change comes back through `preferenceChanged`, which does the actual resizing.
        preferences.setScale(Double(requested))
    }

    private func applyScale() {
        let newScale = CGFloat(preferences.scale)
        guard abs(newScale - scale) > 0.0001 else { return }
        cancelRoaming()
        scale = newScale

        let frame = window.frame
        let size = Self.contentSize(for: newScale)
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY))
        spriteView.frame = NSRect(origin: .zero, size: size)
        scene.size = size
        scene.relayout()

        homeOrigin = window.frame.origin
        persistHomeOrigin()
        scheduleRoam(after: 1.5)
    }

    // MARK: - Appearance and reactions

    public func apply(character: PetCharacter) throws {
        try scene.apply(character: character)
        // Applying a pack resets the scene to plain idle; bring the mood back.
        scene.setState(restingState)
    }

    public func setState(_ state: PetVisualState) {
        scene.setState(state)
    }

    /// The state the pet falls back to whenever it is neither walking nor playing a short reaction.
    /// The habit engine's mood is what usually sets it.
    public private(set) var restingState: PetVisualState = .idle

    public func setRestingState(_ state: PetVisualState) {
        guard state != restingState else { return }
        restingState = state
        if state == .sleepy {
            // A sleepy pet dozes off where it stands instead of wandering about.
            // Pausing also cancels any walk in progress and returns the scene to the resting state.
            setRoamingPaused(true)
        } else {
            setRoamingPaused(false)
            if !isRoaming && !isPerformingActivity {
                scene.setState(state)
            }
        }
    }

    /// Shows a short one-off reaction (joy after a meal, a nap, …), then returns to the resting state.
    /// A walk in progress is cut short; the pet stays where it is until its next stroll.
    public func playReaction(_ state: PetVisualState, duration: TimeInterval) {
        cancelRoaming()
        isPerformingActivity = true
        scene.setState(state)
        requestActiveFrameRate(for: duration + 0.2)
        scheduleActivityTimer(after: duration) { [weak self] in
            self?.completeActivityStep()
        }
    }

    // MARK: - Roaming

    public func setRoamingEnabled(_ enabled: Bool) {
        preferences.roamingEnabled = enabled
    }

    public func setRoamingPaused(_ paused: Bool) {
        roamingPaused = paused
        if paused {
            cancelRoaming()
        } else {
            scheduleRoam(after: 2.0)
        }
    }

    public func moveHome(to origin: CGPoint) {
        cancelRoaming()
        window.setFrameOrigin(origin)
        homeOrigin = window.frame.origin
        persistHomeOrigin()
        scheduleRoam(after: 2.5)
    }

    public func reconcileAfterScreenChange() {
        cancelRoaming()
        window.setFrameOrigin(window.frame.origin)
        homeOrigin = window.frame.origin
        persistHomeOrigin()
        scheduleRoam(after: 2.5)
    }

    public func windowDidMove(_ notification: Notification) {
        onMove?(window.frame)
    }

    static func boundedRoamTarget(
        home: CGPoint,
        requestedOffset: CGVector,
        visibleFrame: CGRect,
        windowSize: CGSize,
        radius: CGFloat = 160
    ) -> CGPoint {
        let offsetX = min(max(requestedOffset.dx, -radius), radius)
        return CGPoint(
            x: min(max(home.x + offsetX, visibleFrame.minX + 8), visibleFrame.maxX - windowSize.width - 8),
            y: min(max(home.y, visibleFrame.minY), visibleFrame.maxY - windowSize.height)
        )
    }

    static func nextRoamStep(
        origin: CGPoint,
        velocity: CGVector,
        target: CGPoint,
        deltaTime: TimeInterval
    ) -> (origin: CGPoint, velocity: CGVector, reachedTarget: Bool) {
        let offset = CGVector(dx: target.x - origin.x, dy: target.y - origin.y)
        let distance = hypot(offset.dx, offset.dy)
        guard distance > 0.6 else {
            return (target, .zero, true)
        }

        let dt = CGFloat(min(max(deltaTime, 0), 1.0 / 30.0))
        guard dt > 0 else { return (origin, velocity, false) }

        let maximumSpeed: CGFloat = 105
        let acceleration: CGFloat = 380
        let braking: CGFloat = 460
        let desiredSpeed = min(maximumSpeed, sqrt(2 * braking * max(distance - 0.5, 0)))
        let desiredVelocity = CGVector(
            dx: offset.dx / distance * desiredSpeed,
            dy: offset.dy / distance * desiredSpeed
        )
        let velocityChange = CGVector(
            dx: desiredVelocity.dx - velocity.dx,
            dy: desiredVelocity.dy - velocity.dy
        )
        let velocityChangeLength = hypot(velocityChange.dx, velocityChange.dy)
        let currentSpeed = hypot(velocity.dx, velocity.dy)
        let changeRate = desiredSpeed < currentSpeed ? braking : acceleration
        let maximumChange = changeRate * dt
        let changeScale = velocityChangeLength > maximumChange && velocityChangeLength > 0
            ? maximumChange / velocityChangeLength
            : 1
        let nextVelocity = CGVector(
            dx: velocity.dx + velocityChange.dx * changeScale,
            dy: velocity.dy + velocityChange.dy * changeScale
        )
        let movement = CGVector(dx: nextVelocity.dx * dt, dy: nextVelocity.dy * dt)
        let movementLength = hypot(movement.dx, movement.dy)
        let movingTowardTarget = movement.dx * offset.dx + movement.dy * offset.dy > 0

        if movingTowardTarget && movementLength >= distance {
            return (target, .zero, true)
        }

        return (
            CGPoint(x: origin.x + movement.dx, y: origin.y + movement.dy),
            nextVelocity,
            false
        )
    }

    // MARK: - Preferences

    private func preferenceChanged(_ key: PetPreferences.Key) {
        switch key {
        case .scale:
            applyScale()
        case .roamingEnabled:
            if preferences.roamingEnabled {
                scheduleRoam(after: 1.5)
            } else {
                cancelRoaming()
            }
        case .alwaysOnTop:
            applyAlwaysOnTop()
        case .bodyColorHex:
            scene.setBodyColor(preferences.bodyColor)
        case .opacity:
            scene.setOpacity(preferences.opacity)
        case .activity, .roamRadius, .clickSound, .needsRate, .personality, .launchAtLogin:
            // Read the moment they are used, or handled somewhere else.
            break
        }
    }

    private func applyAlwaysOnTop() {
        window.level = preferences.alwaysOnTop ? PetWindow.alwaysOnTopLevel : .normal
    }

    // MARK: - Frame rate

    /// Runs at full frame rate for a while, for a quick movement that is not a walk or a drag.
    private func requestActiveFrameRate(for duration: TimeInterval) {
        frameRateResetTask?.cancel()
        setPreferredFrameRate(Self.activeFrameRate)
        let task = DispatchWorkItem { [weak self] in self?.updateFrameRate() }
        frameRateResetTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: task)
    }

    /// The looks that move fast enough to need every frame; everything else is slow enough at half.
    private static let quickLooks: Set<PetVisualState> = [.walkLeft, .walkRight, .happy]

    private func updateFrameRate() {
        let movingQuickly = isRoaming || spriteView.isPointerDown || Self.quickLooks.contains(scene.visualState)
        setPreferredFrameRate(movingQuickly ? Self.activeFrameRate : Self.restingFrameRate)
    }

    private func setPreferredFrameRate(_ frameRate: Int) {
        guard frameRate != framesPerSecond else { return }
        framesPerSecond = frameRate
        spriteView.preferredFramesPerSecond = frameRate
        displayLink?.preferredFrameRateRange = Self.frameRateRange(frameRate)
    }

    private static func frameRateRange(_ frameRate: Int) -> CAFrameRateRange {
        CAFrameRateRange(minimum: Float(frameRate), maximum: Float(frameRate), preferred: Float(frameRate))
    }

    // MARK: - Activity

    private func beginUserDrag() {
        cancelRoaming()
    }

    private func endUserDrag() {
        homeOrigin = window.frame.origin
        persistHomeOrigin()
        scene.setState(restingState)
        scheduleRoam(after: 2.5)
    }

    private func persistHomeOrigin() {
        UserDefaults.standard.set(homeOrigin.x, forKey: "desktoppet.position.x")
        UserDefaults.standard.set(homeOrigin.y, forKey: "desktoppet.position.y")
    }

    private func scheduleRoam(after delay: TimeInterval? = nil) {
        roamTimer?.invalidate()
        roamTimer = nil
        guard isRoamingEnabled, !roamingPaused, !isHidden, !isRoaming, !isPerformingActivity else { return }
        // The more active the pet, the sooner it starts something.
        let interval = delay ?? max(2, Double.random(in: 4.5...10.5) / preferences.activity)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.beginActivityBurst() }
        }
        RunLoop.main.add(timer, forMode: .common)
        roamTimer = timer
    }

    private func beginActivityBurst() {
        guard isRoamingEnabled, !roamingPaused, !isRoaming, !isPerformingActivity else { return }
        activitiesRemaining = Int.random(in: 1...2)
        beginNextActivity()
    }

    private func beginNextActivity() {
        guard isRoamingEnabled, !roamingPaused, activitiesRemaining > 0 else {
            finishActivityBurst()
            return
        }
        isPerformingActivity = true
        let choice = Int.random(in: 0..<100)
        if choice < 45 {
            beginRoam()
            return
        }

        let state: PetVisualState
        let duration: TimeInterval
        // A pet that is hungry, bored or unwell grumbles instead of laughing.
        let cheerful = restingState == .idle
        switch choice {
        case 45..<67:
            state = cheerful ? .happy : .talking
            duration = cheerful ? 1.15 : 1.0
        case 67..<85:
            state = .confused
            duration = 1.35
        default:
            state = .talking
            duration = 1.0
        }
        scene.setState(state)
        scheduleActivityTimer(after: duration) { [weak self] in
            self?.completeActivityStep()
        }
    }

    private func scheduleActivityTimer(after delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        roamTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            Task { @MainActor in action() }
        }
        RunLoop.main.add(timer, forMode: .common)
        roamTimer = timer
    }

    private func beginRoam() {
        guard isRoamingEnabled, !roamingPaused, !isRoaming,
              let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let radius = CGFloat(preferences.roamRadius)
        let direction: CGFloat = Bool.random() ? 1 : -1
        let requested = CGVector(
            dx: direction * CGFloat.random(in: radius * 0.45...radius),
            dy: 0
        )
        let target = Self.boundedRoamTarget(
            home: homeOrigin,
            requestedOffset: requested,
            visibleFrame: visible,
            windowSize: window.frame.size,
            radius: radius
        )
        let current = window.frame.origin
        let distance = hypot(target.x - current.x, target.y - current.y)
        guard distance > 18 else {
            completeActivityStep()
            return
        }

        startMovement(to: target, returningHome: false)
    }

    private func startMovement(to target: CGPoint, returningHome: Bool) {
        let current = window.frame.origin
        isRoaming = true
        isReturningHome = returningHome
        roamTarget = target
        roamPosition = current
        let offset = CGVector(dx: target.x - current.x, dy: target.y - current.y)
        let distance = hypot(offset.dx, offset.dy)
        let startingSpeed: CGFloat = min(48, distance * 0.8)
        roamVelocity = distance > 0
            ? CGVector(
                dx: offset.dx / distance * startingSpeed,
                dy: offset.dy / distance * startingSpeed
            )
            : .zero
        lastRoamUpdateTime = nil
        scene.setState(target.x < current.x ? .walkLeft : .walkRight)
    }

    @objc private func displayLinkDidFire(_ displayLink: CADisplayLink) {
        updateRoaming(at: displayLink.timestamp)
        updateMousePassThrough()
    }

    private func updateMousePassThrough() {
        let ignores: Bool
        if spriteView.shouldKeepReceivingMouseEvents {
            ignores = false
        } else {
            let screenPoint = NSEvent.mouseLocation
            if !window.frame.contains(screenPoint) {
                ignores = true
            } else {
                let windowPoint = window.convertPoint(fromScreen: screenPoint)
                ignores = !scene.isOpaque(at: scene.convertPoint(fromView: windowPoint))
            }
        }
        // Telling the window server is not free, so only do it when something actually changes.
        if window.ignoresMouseEvents != ignores {
            window.ignoresMouseEvents = ignores
        }
    }

    private func updateRoaming(at currentTime: TimeInterval) {
        guard isRoaming, let target = roamTarget, let position = roamPosition else {
            lastRoamUpdateTime = nil
            return
        }
        guard let previousTime = lastRoamUpdateTime else {
            lastRoamUpdateTime = currentTime
            return
        }
        lastRoamUpdateTime = currentTime

        let step = Self.nextRoamStep(
            origin: position,
            velocity: roamVelocity,
            target: target,
            deltaTime: currentTime - previousTime
        )
        roamPosition = step.origin
        roamVelocity = step.velocity
        window.setFrameOrigin(step.origin)

        if step.reachedTarget {
            isRoaming = false
            roamTarget = nil
            roamPosition = nil
            roamVelocity = .zero
            lastRoamUpdateTime = nil
            if isReturningHome {
                isReturningHome = false
                completeActivityStep()
            } else {
                scene.setState(restingState)
                scheduleActivityTimer(after: 0.16) { [weak self] in
                    self?.startMovement(to: self?.homeOrigin ?? step.origin, returningHome: true)
                }
            }
        }
    }

    private func completeActivityStep() {
        scene.setState(restingState)
        isPerformingActivity = false
        isReturningHome = false
        activitiesRemaining = max(activitiesRemaining - 1, 0)
        if activitiesRemaining > 0, isRoamingEnabled, !roamingPaused {
            scheduleActivityTimer(after: Double.random(in: 0.4...0.9)) { [weak self] in
                self?.beginNextActivity()
            }
        } else {
            finishActivityBurst()
        }
    }

    private func finishActivityBurst() {
        scene.setState(restingState)
        isPerformingActivity = false
        activitiesRemaining = 0
        scheduleRoam()
    }

    private func cancelRoaming() {
        roamTimer?.invalidate()
        roamTimer = nil
        isRoaming = false
        isReturningHome = false
        isPerformingActivity = false
        activitiesRemaining = 0
        roamTarget = nil
        roamPosition = nil
        roamVelocity = .zero
        lastRoamUpdateTime = nil
        scene.setState(restingState)
    }

    private static func restoredOrigin(size: NSSize) -> CGPoint {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "desktoppet.position.x") != nil,
           defaults.object(forKey: "desktoppet.position.y") != nil {
            return CGPoint(
                x: defaults.double(forKey: "desktoppet.position.x"),
                y: defaults.double(forKey: "desktoppet.position.y")
            )
        }
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        return CGPoint(x: visible.maxX - size.width - 70, y: visible.minY + 54)
    }
}
