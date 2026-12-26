import AppKit
import QuartzCore
import SpriteKit
import SwiftUI

// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
// Local changes: sizes and roaming read from `PetPreferences`, frame rate follows what the pet is
// doing, and it can be resized by gesture and hidden.
@MainActor
public final class PetWindowController: NSObject, SKViewDelegate, NSWindowDelegate {
    public var onPrimaryClick: (() -> Void)?
    public var onDoubleClick: (() -> Void)?
    public var menuProvider: (() -> NSMenu?)?
    public var onMove: ((NSRect) -> Void)?
    /// Asks for a sound: a poke, being picked up, being set down. The engine does not play them.
    public var onSound: ((PetSound) -> Void)?
    /// Something was done to the pet by hand, worth answering beyond its looks.
    public enum Handling { case petted, dizzied, annoyed, dozedOff }
    public var onHandled: ((Handling) -> Void)?

    /// Files are held over the pet: whether it would eat any of them.
    public var onFilesOffered: (([URL]) -> Bool)?
    /// Files were let go over its mouth, at a point of the window.
    public var onFilesDropped: (([URL], CGPoint) -> Bool)?

    /// Something it holds is pulled out: the files there are, or none. Then whether somebody took them.
    var onPulled: ((UUID) -> [URL])?
    var onPullEnded: ((UUID, Bool) -> Void)?

    /// Whether it has room for another file at all, before it is known what the file is.
    public var hasRoomForFiles: (() -> Bool)?
    /// The same for text, links and pictures that are no files.
    var onScrapOffered: ((PetSpriteView.Scrap) -> Bool)?
    var onScrapFed: ((PetSpriteView.Scrap, CGPoint) -> Bool)?

    /// It is looking for something to do: whether it has gone to see another slime.
    var onSeeksCompany: (() -> Bool)?
    /// The pet a file at this place of the screen is meant for; `nil` where there is only this one.
    var nearestPet: ((CGPoint) -> PetWindowController?)?
    /// Takes it onto other apps' windows.
    private(set) lazy var climber = Climber(pet: self)
    private(set) lazy var bumper = Bumper(pet: self)
    /// How many there are on the desktop, itself included.
    var crowd: () -> Int = { 1 }
    /// The visit it is taking part in.
    private(set) var meeting: Meeting?
    private var onArrival: (() -> Void)?

    /// The sizes offered in the menu, as multiples of the normal size.
    public static let scales: [CGFloat] = [0.75, 1, 1.25, 1.5]
    /// Full frame rate, for walking, bouncing and dragging.
    public static let activeFrameRate: Int = 60
    /// Enough for breathing, blinking and slow swaying, at about half the cost.
    public static let restingFrameRate: Int = 30

    public let window: PetWindow
    public let scene: PetScene
    public let preferences: PetPreferences
    public let spriteView: PetSpriteView
    /// Holds the sprite view and, under it, the pane the glass is drawn on.
    let hostView = NSView()
    /// Draws the body as glass, when it is drawn as glass.
    lazy var glass = GlassRenderer(columns: scene.jelly.columns, rows: scene.jelly.rows)
    private var glassView: GlassView?
    /// Pictures of the screen behind the pet, while it is glass.
    var backdrop: BackdropSource?
    /// Whether those pictures are of the screen itself, which takes the user's permission.
    private var showsScreen = true
    /// Stands in for the setting, for trying the glass without keeping it.
    private var refractionOverride: Bool?
    /// Looks whether permission to record the screen has been given meanwhile.
    private var permissionCheck: Timer?
    /// The glass is not drawn again before this time, after drawing it took suspiciously long.
    private var glassPausedUntil: CFAbsoluteTime = 0
    /// Whether the screen may be recorded, and how the user is asked. The real ones are the system's;
    /// tests bring their own, so that no system prompt is ever put up by a test.
    var screenCaptureAllowed = { ScreenCaptureAccess.isAllowed }
    var requestScreenCapture = { ScreenCaptureAccess.request() }
    /// Makes the source of pictures of the screen itself. Tests put a stand-in here, so that no test
    /// ever records the screen.
    var makeScreenSource: (MTLDevice) -> BackdropSource = { ScreenBackdropSource(device: $0) }
    private var homeOrigin: CGPoint
    private var roamTimer: Timer?
    private var isRoaming = false
    private var isReturningHome = false
    private var isPerformingActivity = false
    private var activitiesRemaining = 0
    private var roamingPaused = false
    private var isHidden = false
    /// Watches the pointer for a hand stroking the pet.
    private var strokes = StrokeDetector()
    /// When hearts last rose while it was being stroked.
    private var lastPettingHeartsAt: TimeInterval = 0
    /// The time, for the pet's hours (see `DayRhythm`). Tests set their own.
    var clock: () -> Date = { Date() }
    /// When someone last did something to the pet: poked, carried, stroked or looked after it.
    private(set) var lastTouched = Date()
    /// What the habit engine's mood calls for, before the time of day has its say.
    private var moodState: PetVisualState = .idle
    /// Looks at the time now and then, for dozing off late at night.
    private var clockTimer: Timer?
    /// When the latest pokes came, for telling when it has had enough of them.
    private var pokes: [TimeInterval] = []
    /// Pokes within `pokeSpan` seconds that make it cross.
    static let pokesToAnnoy = 6
    static let pokeSpan: TimeInterval = 2.5
    /// Its speed along the ground after being thrown, in points per second; `nil` when not sliding.
    private(set) var slideSpeed: CGFloat?
    private var slideSettleWork: DispatchWorkItem?
    /// Where the slime's window is, to a fraction of a point (see `slimeMoved`).
    private var slimeX: CGFloat?
    private var lastSlideTime: TimeInterval?
    /// Let go faster than this sideways, in points per second, it is thrown rather than set down.
    static let throwSpeed: CGFloat = 450
    /// While `demoPetting` runs: the real pointer is not looked at.
    private var pointerIsMadeUp = false
    /// Times it has to turn back, stroking, before it counts as being petted.
    static let pettingTurns = 2
    private var displayLink: CADisplayLink?
    private var roamTarget: CGPoint?
    private var roamPosition: CGPoint?
    private var roamVelocity = CGVector.zero
    private var lastRoamUpdateTime: TimeInterval?
    private var frameRateResetTask: DispatchWorkItem?
    private var preferencesToken: UUID?
    private var resizeSettleTask: DispatchWorkItem?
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
        spriteView.autoresizingMask = [.width, .height]
        hostView.frame = NSRect(origin: .zero, size: size)
        hostView.wantsLayer = true
        hostView.addSubview(spriteView)

        let origin = Self.restoredOrigin(size: size, preferences: self.preferences)
        homeOrigin = origin
        window = PetWindow(contentView: hostView, origin: origin, size: size)
        super.init()
        window.delegate = self
        spriteView.delegate = self
        applyAlwaysOnTop()
        // The glass has to be drawn in the very shape the scene has put the body in this frame.
        scene.onFrame = { [weak self] in self?.drawGlass() }

        // Feedback comes on the press. Waiting for mouse-up and then for the double-click
        // interval (upstream's way of telling a click from a double-click) felt like a lag of half a second.
        spriteView.onPress = { [weak self] point in
            guard let self else { return }
            self.scene.playClickReaction(at: point)
            self.onSound?(.squish)
            self.requestActiveFrameRate(for: 0.6)
            self.poked(at: ProcessInfo.processInfo.systemUptime)
        }
        spriteView.onPrimaryClick = { [weak self] in self?.onPrimaryClick?() }
        spriteView.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.scene.playClickReaction(at: nil)
            // A cross pet is in no mood for a game.
            guard self.scene.visualState != .annoyed else { return }
            self.onDoubleClick?()
        }
        spriteView.menuProvider = { [weak self] in self?.menuProvider?() }
        spriteView.onDragBegan = { [weak self] point in self?.beginUserDrag(at: point) }
        spriteView.onDragEnded = { [weak self] in self?.endUserDrag() }
        spriteView.heldItem = { [weak self] point in
            guard let self else { return nil }
            return self.scene.belly.heldItem(at: self.scene.convertPoint(fromView: point))
        }
        spriteView.onPullBegan = { [weak self] id in self?.pullOut(id) }
        spriteView.onPullEnded = { [weak self] id, taken in
            guard let self else { return }
            if taken { self.scene.belly.finish(id) } else { self.scene.belly.setAway(false, id) }
            self.scene.playWobble(intensity: 0.5)
            self.onPullEnded?(id, taken)
        }
        spriteView.onScale = { [weak self] factor in
            self?.setScale((self?.scale ?? 1) * factor)
        }
        spriteView.onPointerDownChanged = { [weak self] _ in self?.updateFrameRate() }
        spriteView.registerForDraggedTypes([.fileURL] + PetSpriteView.scrapTypes)
        spriteView.onFilesOver = { [weak self] files in
            guard let self, !self.isHidden, self.onFilesOffered?(files) == true else {
                self?.turnDownFood()
                return false
            }
            self.openMouth()
            return true
        }
        spriteView.copiesFiles = { [weak self] in
            guard let preferences = self?.preferences else { return false }
            return preferences.job == .folder && preferences.sendsCopies
        }
        spriteView.onScrapOver = { [weak self] scrap in
            guard let self, !self.isHidden, self.onScrapOffered?(scrap) == true else {
                self?.turnDownFood()
                return false
            }
            self.openMouth()
            return true
        }
        spriteView.onScrapDropped = { [weak self] scrap, point in
            guard let self else { return false }
            let (taker, place) = self.taker(at: point)
            if taker !== self { self.shutMouth() }
            if taker.onScrapFed?(scrap, place) == true { return true }
            taker.shutMouth()
            return false
        }
        spriteView.onFilesLeft = { [weak self] in
            // Still close by, it goes on hoping (`updateFood`).
            if self?.food == FoodWatch.none { self?.shutMouth() }
        }
        spriteView.onFilesDropped = { [weak self] files, point in
            guard let self else { return false }
            let (taker, place) = self.taker(at: point)
            if taker !== self {
                self.shutMouth()
                // It has not been asked yet, and it may want something else than this one.
                guard taker.onFilesOffered?(files) == true else { return false }
            }
            if taker.onFilesDropped?(files, place) == true { return true }
            taker.shutMouth()
            return false
        }
        scene.onVisualStateChange = { [weak self] _ in self?.updateFrameRate() }
        scene.onQuickMotion = { [weak self] duration in self?.requestActiveFrameRate(for: duration + 0.1) }
        scene.onDrift = { [weak self] points in self?.slimeMoved(by: points) ?? 0 }

        let displayLink = window.displayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
        displayLink.preferredFrameRateRange = Self.frameRateRange(Self.activeFrameRate)
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink

        preferencesToken = self.preferences.observe { [weak self] key in self?.preferenceChanged(key) }
        let clockTimer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.applyRestingState()
                self?.dressUp()
            }
        }
        RunLoop.main.add(clockTimer, forMode: .common)
        self.clockTimer = clockTimer
        try scene.apply(character: character)
        window.bodyInsets = scene.bodyInsets
        // The colour has to be applied explicitly: loading a pack always starts from the artwork itself.
        scene.setBodyColor(self.preferences.bodyColor)
        scene.setOpacity(self.preferences.opacity)
        dressUp()
        updateRefraction()
    }

    private func dressUp() {
        scene.setWearsHat(preferences.dressesUp && Holiday.isChristmas(clock()))
    }

    public func show() {
        isHidden = false
        scene.glideFriction = SlimeBody.friction(for: preferences.groundFriction)
        standOnTheGround()
        spriteView.isPaused = false
        displayLink?.isPaused = false
        window.orderFrontRegardless()
        scheduleRoam(after: 2.5)
        updateRefraction()
    }

    public func hide() {
        cancelRoaming()
        goHomeAtOnce()
        isHidden = true
        window.orderOut(nil)
        systemGlassView?.isHidden = true
        serverGlassView?.isHidden = true
        // Nothing is on screen, so there is nothing to draw or to watch for.
        spriteView.isPaused = true
        displayLink?.isPaused = true
        backdrop?.stop()
        bubble.close()
    }

    /// Takes it off the desktop for good. Everything that would keep it going is stopped.
    func dismiss() {
        hide()
        slideSettleWork?.cancel()
        roamTimer?.invalidate()
        clockTimer?.invalidate()
        displayLink?.invalidate()
        displayLink = nil
        preferencesToken.map(preferences.removeObserver)
        window.close()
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
        hostView.frame = NSRect(origin: .zero, size: size)
        spriteView.frame = hostView.bounds
        glassView?.frame = hostView.bounds
        systemGlassView?.frame = hostView.bounds
        serverGlassView?.frame = hostView.bounds
        scene.size = size
        scene.relayout()
        let feet = frame.minY + window.bodyInsets.bottom, homeFeet = homeOrigin.y + window.bodyInsets.bottom
        window.bodyInsets = scene.bodyInsets
        window.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: feet - window.bodyInsets.bottom))
        // The sheets are kept at the detail this size shows.
        if let character = scene.currentCharacter { glass?.loadLens(from: character, kept: scene.detail.kept) }

        homeOrigin = climber.perch == nil ? window.frame.origin
            : CGPoint(x: homeOrigin.x + (frame.width - size.width) / 2, y: homeFeet - window.bodyInsets.bottom)
        persistHomeOrigin()
        scheduleRoam(after: 1.5)

        // A soft body settles after being stretched. While a slider is still being dragged the size
        // keeps changing, so wait for it to come to rest first.
        resizeSettleTask?.cancel()
        let settle = DispatchWorkItem { [weak self] in self?.scene.playWobble(intensity: 0.6) }
        resizeSettleTask = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: settle)
    }

    // MARK: - Appearance and reactions

    public func apply(character: PetCharacter) throws {
        try scene.apply(character: character)
        window.bodyInsets = scene.bodyInsets
        // Applying a pack resets the scene to plain idle; bring the mood back.
        scene.setState(restingState)
        updateRefraction()
    }

    // MARK: - Speech

    private let bubble = MessageBubble()

    /// Whether a message is up over the pet's head.
    public var isSpeaking: Bool { bubble.isActive }

    /// The pet says something in a speech bubble over its head. The bubble is the system's own, which
    /// on macOS 26 and later is Liquid Glass. Nothing comes of it while the user has turned bubbles
    /// off, while the pet is out of sight, or while it is on the move: a bubble stays where it was
    /// put up, so one is taken down as soon as the pet moves.
    public func say(_ message: String, for duration: TimeInterval? = nil) {
        guard preferences.showMessages, !isHidden, !isRoaming, question == nil, !message.isEmpty else { return }
        bubble.show(message, above: scene.speechAnchor, in: spriteView, windowLevel: window.level, for: duration)
    }

    // MARK: - Glass

    public var isRefracting: Bool { scene.isRefracting }

    /// How the body is drawn while it is glass.
    public enum GlassStyle {
        /// The clear lens of `GlassRenderer`, bending what is behind the window by itself: the window
        /// server does the bending (see `WindowServerGlass`), so no picture of the screen is read and
        /// no permission is asked for. What is used wherever the window server allows it.
        case windowServer
        /// The same lens, over a picture of the screen behind the pet. Reading the screen takes the
        /// user's permission to record it.
        case lens
        /// The system's own Liquid Glass, where there is one (macOS 26 and later). The system takes
        /// in what is behind the window itself, so no picture of the screen is read and no
        /// permission is asked for. The body then looks as the system's glass does, a little
        /// smoked, rather than like a clear lens.
        case system
    }

    /// What the system's glass is to show: the body's outline and its colour.
    private struct SystemGlassShape: Equatable {
        let points: [CGPoint]
        let inner: [CGPoint]
        let tint: NSColor?
        let clear: Bool
        let wash: Double
    }

    /// The colour given to the system's glass: the body's own, at `amount` of its strength. The
    /// system takes a colour whole, which is far more than the clear body ever had of it.
    private var systemGlassColour: NSColor? {
        scene.glassTint.map { $0.withAlphaComponent(systemGlassTintAmount) }
    }

    /// Which glass is drawn: the lens, bent by the window server where it can be and the setting does
    /// not ask for a picture of the screen; or whatever was asked for in `setGlassStyle`.
    public var glassStyle: GlassStyle {
        if let glassStyleOverride { return glassStyleOverride }
        return preferences.glassUsesScreenCapture || !WindowServerGlass.isSupported ? .lens : .windowServer
    }
    /// Asked for at launch, for trying the others.
    private var glassStyleOverride: GlassStyle?
    // How the system's glass looks, as chosen for the pet: a rim of its clear glass about a middle
    // that is left quite clear, half of the body's colour in the glass and a touch of it over the
    // middle. The ordinary glass is smoked, and over the whole body the pet is a grey marble.
    // `--system-glass …` changes them, for trying other looks.
    /// Whether the system's glass is its clear one, which lets more of what is behind show, rather
    /// than its ordinary one.
    public var systemGlassIsClear = true
    /// How much of its colour the system's glass takes: 0 none, 1 all of it.
    public var systemGlassTintAmount: CGFloat = 0.5
    /// How wide a rim of glass to draw round the body, as a share of the frame's height, leaving its
    /// middle quite clear: `nil` for glass over the whole body.
    public var systemGlassRim: CGFloat? = 0.12
    /// Whether the system's glass is drawn as in daylight, whatever the user's appearance.
    public var systemGlassLight = false
    /// How much of its colour is washed over the body where the glass leaves its middle clear.
    public var systemGlassWash: Double = 0.12
    /// The system's glass, under the sprite view: a plain view that holds an `NSHostingView` of
    /// `SystemGlassBody`, and that has the sprite's place, turning and scale set on its layer.
    private var systemGlassView: NSView?
    private var systemGlassHost: NSHostingView<AnyView>?
    /// What the system's glass was last told, so that it is left alone while nothing changes.
    private var systemGlassShown: SystemGlassShape?
    /// How often the system's glass has been given a new shape. Each one has the system work the
    /// glass out again, so while the pet only stands and breathes there should be next to none.
    private(set) var systemGlassShapeChanges = 0

    /// Whether the system's glass is what is drawn when the body is glass. Where the system has no
    /// glass of its own, the lens is drawn whatever was asked for.
    private var usesSystemGlass: Bool { glassStyle == .system && SystemGlass.isSupported }

    /// Whether the window server bends the picture behind the glass. Where it cannot, the lens is
    /// drawn over a picture of the screen instead.
    private var usesWindowServerGlass: Bool {
        glassStyle == .windowServer && WindowServerGlass.isSupported && glass?.canDrawForTheWindowServer == true
    }

    /// Whether the glass is drawn from a picture of the screen, which takes permission to record it.
    private var readsTheScreen: Bool { !usesSystemGlass && !usesWindowServerGlass }

    /// The window server's glass, under the sprite view.
    private(set) var serverGlassView: WindowServerGlassView?

    public func setGlassStyle(_ style: GlassStyle) {
        guard style != glassStyleOverride else { return }
        glassStyleOverride = style
        updateRefraction()
    }

    /// How strong the glass is, its colour aside: that follows the pet's body colour.
    public var glassLook = GlassRenderer.Look()

    /// Draws the body as glass that refracts the desktop behind it, or as it is drawn in its
    /// sheet. The first takes permission to record the screen: the first time it is switched on,
    /// the user is asked for it here. The pictures only ever go through the pet; none is kept.
    public func setRefraction(_ enabled: Bool) {
        refractionOverride = nil
        if preferences.refractionEnabled != enabled {
            // Changing the setting brings the glass in line, and asks for permission if it is needed.
            preferences.refractionEnabled = enabled
        } else {
            updateRefraction()
        }
    }

    /// The same for this launch only, without keeping the setting (`--refraction`).
    public func tryRefraction() {
        refractionOverride = true
        updateRefraction()
    }

    /// Whether the glass has a picture of the screen behind it yet.
    public var hasBackdrop: Bool { backdrop?.picture != nil }

    /// The same for trying it out, without keeping it: a test pattern stands in for the screen, so
    /// no permission is needed (`--demo refraction`).
    public func showPatternThroughGlass() {
        guard let glass else { return }
        backdrop?.stop()
        backdrop = PatternBackdropSource(device: glass.device)
        showsScreen = false
        // The pattern is a picture: it is the lens that draws pictures.
        glassStyleOverride = .lens
        refractionOverride = true
        updateRefraction()
    }

    /// Brings the glass in line with what is asked for and with what can be done.
    private func updateRefraction() {
        let asked = refractionOverride ?? preferences.refractionEnabled
        guard asked, !isHidden, scene.canRefract, let glass, let character = scene.currentCharacter else {
            endPermissionCheck()
            backdrop?.stop()
            scene.setRefracting(false)
            // The pane keeps the last picture drawn on it until it is drawn to again, so it is put out of sight.
            glassView?.isHidden = true
            systemGlassView?.isHidden = true
            serverGlassView?.isHidden = true
            return
        }
        scene.setRefracting(true)
        if usesSystemGlass {
            serverGlassView?.isHidden = true
            if #available(macOS 26.0, *) { showSystemGlass() }
            return
        }
        systemGlassView?.isHidden = true
        glass.loadLens(from: character, kept: scene.detail.kept)
        if usesWindowServerGlass {
            showWindowServerGlass(drawnBy: glass)
            return
        }
        serverGlassView?.isHidden = true
        let allowed = !showsScreen || screenCaptureAllowed()
        if glassView == nil {
            let view = GlassView(frame: hostView.bounds, device: glass.device)
            view.autoresizingMask = [.width, .height]
            hostView.addSubview(view, positioned: .below, relativeTo: spriteView)
            glassView = view
        }
        glassView?.isHidden = false
        if backdrop == nil {
            if showsScreen {
                backdrop = makeScreenSource(glass.device)
            } else {
                backdrop = PatternBackdropSource(device: glass.device)
            }
            backdrop?.setFrameRate(framesPerSecond)
        }
        if !allowed {
            // Waiting for the user to allow it: the glass is shown, with no desktop behind it yet.
            backdrop?.stop()
            awaitPermission()
        } else {
            endPermissionCheck()
            backdrop?.start()
        }
    }

    /// The user may allow the screen to be recorded while the pet is running, so look once a second.
    private func awaitPermission() {
        guard permissionCheck == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.screenCaptureAllowed() else { return }
                self.updateRefraction()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionCheck = timer
    }

    private func endPermissionCheck() {
        permissionCheck?.invalidate()
        permissionCheck = nil
    }

    /// Draws the glass in the shape the scene has just put the body in.
    private func drawGlass() {
        scene.drawsEveryFrame = scene.isRefracting && !usesWindowServerGlass
        guard scene.isRefracting else { return }
        if usesSystemGlass {
            if #available(macOS 26.0, *) { updateSystemGlass() }
            return
        }
        guard let glass, let pose = scene.glassPose(), CFAbsoluteTimeGetCurrent() > glassPausedUntil else { return }
        let started = CFAbsoluteTimeGetCurrent()
        if usesWindowServerGlass {
            guard let serverGlassView, !serverGlassView.isHidden else { return }
            glass.draw(in: serverGlassView, pose: pose, look: currentLook())
        } else {
            guard let glassView else { return }
            backdrop?.track(window: window)
            glass.draw(in: glassView, pose: pose, look: currentLook(), backdrop: backdrop?.picture, window: ScreenGeometry.rect(of: window))
        }
        if CFAbsoluteTimeGetCurrent() - started > 0.25 {
            // The view was not ready to be drawn, and held everything up: give it a moment.
            glassPausedUntil = CFAbsoluteTimeGetCurrent() + 1
        }
    }

    /// How the glass looks this frame: as set, in the pet's colour and as solid as the pet is.
    private func currentLook() -> GlassRenderer.Look {
        var look = glassLook.withColour(Float(preferences.colourDepth))
        if let colour = scene.glassTint?.usingColorSpace(.sRGB) {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            look.tint = SIMD3(Float(red), Float(green), Float(blue))
        }
        look.opacity = Float(scene.body.alpha)
        return look
    }

    /// Puts the window server's glass under the sprite view in place of the lens over a picture.
    private func showWindowServerGlass(drawnBy glass: GlassRenderer) {
        // Nothing is read from the screen: there is no permission to wait for and no picture to take.
        endPermissionCheck()
        backdrop?.stop()
        glassView?.isHidden = true
        if serverGlassView == nil, let view = WindowServerGlassView(frame: hostView.bounds, device: glass.device) {
            view.autoresizingMask = [.width, .height]
            hostView.addSubview(view, positioned: .below, relativeTo: spriteView)
            serverGlassView = view
        }
        serverGlassView?.frame = hostView.bounds
        serverGlassView?.isHidden = false
    }

    /// Puts the system's glass under the sprite view in place of the lens, cut to the body as it is now.
    @available(macOS 26.0, *)
    private func showSystemGlass() {
        // Nothing is read from the screen: there is no permission to wait for and no picture to take.
        endPermissionCheck()
        backdrop?.stop()
        glassView?.isHidden = true
        if systemGlassView == nil {
            // The hosting view sits in a plain view of its own. What is drawn in it is carried along
            // from frame to frame by setting that view's layer, which costs next to nothing. Giving
            // the glass a new shape instead would have the system work it out again every frame, for
            // the breathing alone.
            let holder = TopDownView(frame: hostView.bounds)
            holder.wantsLayer = true
            holder.autoresizingMask = [.width, .height]
            let host = NSHostingView(rootView: AnyView(SystemGlassBody(points: [], tint: nil, clear: systemGlassIsClear, inner: [], wash: 0)))
            // It fills the window: nothing needs to ask it how large it would like to be.
            host.sizingOptions = []
            host.frame = holder.bounds
            host.autoresizingMask = [.width, .height]
            holder.addSubview(host)
            hostView.addSubview(holder, positioned: .below, relativeTo: spriteView)
            systemGlassView = holder
            systemGlassHost = host
        }
        systemGlassView?.frame = hostView.bounds
        systemGlassView?.isHidden = false
        systemGlassShown = nil
        updateSystemGlass()
    }

    /// Gives the system's glass the shape of the body's frame and of its soft body, when that is not
    /// the shape it has; the sprite's place, turning and scale this very frame, the glass being
    /// carried along by them; and its colour and how solid it is.
    @available(macOS 26.0, *)
    private func updateSystemGlass() {
        guard let holder = systemGlassView, !holder.isHidden, let host = systemGlassHost,
              let outline = scene.bodyOutline(rim: systemGlassRim) else { return }
        let height = holder.bounds.height
        // The shape of the body at rest, counted from the top as a view's points are, and no finer
        // than a quarter of a point: a soft body is a long time trembling after it has come to rest,
        // far below what can be seen, and every frame of that would be a new shape for the glass.
        func laidOut(_ points: [CGPoint]) -> [CGPoint] {
            points.map { point in
                let at = outline.rest.scenePoint(point)
                return CGPoint(x: (at.x * 4).rounded() / 4, y: ((height - at.y) * 4).rounded() / 4)
            }
        }
        let points = laidOut(outline.points), inner = laidOut(outline.inner)
        let shape = SystemGlassShape(points: points, inner: inner, tint: systemGlassColour, clear: systemGlassIsClear, wash: systemGlassWash)
        if shape != systemGlassShown {
            systemGlassShown = shape
            systemGlassShapeChanges += 1
            host.rootView = AnyView(SystemGlassBody(
                points: points, tint: shape.tint.map { Color(nsColor: $0) }, clear: shape.clear, inner: inner, wash: shape.wash
            ))
        }
        if let layer = holder.layer {
            var placement = Self.placement(of: outline, height: height)
            if !layer.isGeometryFlipped {
                // A layer that counts from the bottom: the placement, made for one that counts from
                // the top, has to be turned over to be the same change of place in its coordinates.
                placement = CGAffineTransform(a: placement.a, b: -placement.b, c: -placement.c, d: placement.d,
                                              tx: placement.tx + placement.c * height, ty: height - placement.ty - placement.d * height)
            }
            layer.sublayerTransform = CATransform3DMakeAffineTransform(placement)
        }
        // The system's glass takes its look from the appearance it is drawn in.
        let look = systemGlassLight ? NSAppearance(named: .aqua) : nil
        if holder.appearance?.name != look?.name { holder.appearance = look }
        // The body's own solidity stands for the glass's.
        if holder.alphaValue != scene.body.alpha { holder.alphaValue = scene.body.alpha }
    }

    /// How the sprite is placed this frame as against where it rests, for the layer the system's glass
    /// is drawn on. `height` is how high the glass is: its points are counted from the top and the
    /// scene's from the bottom.
    nonisolated static func placement(of outline: PetScene.BodyOutline, height: CGFloat) -> CGAffineTransform {
        func flipped(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: height - point.y) }
        func carried(_ point: CGPoint) -> CGPoint {
            let rest = outline.rest
            let inFrame = CGPoint(x: (point.x - rest.origin.x) / rest.xAxis.x, y: (point.y - rest.origin.y) / rest.yAxis.y)
            return flipped(outline.now.scenePoint(inFrame))
        }
        let origin = carried(flipped(.zero))
        let across = carried(flipped(CGPoint(x: 1, y: 0)))
        let up = carried(flipped(CGPoint(x: 0, y: 1)))
        return CGAffineTransform(a: across.x - origin.x, b: across.y - origin.y,
                                 c: up.x - origin.x, d: up.y - origin.y, tx: origin.x, ty: origin.y)
    }

    public func setState(_ state: PetVisualState) {
        scene.setState(state)
    }

    /// The state the pet falls back to whenever it is neither walking nor playing a short reaction.
    /// The habit engine's mood is what usually sets it.
    public private(set) var restingState: PetVisualState = .idle

    public func setRestingState(_ state: PetVisualState) {
        moodState = state
        applyRestingState()
    }

    /// Settles on the look to rest in, from the mood and the time of day, and takes it on.
    func applyRestingState() {
        let wasDozing = restingState == .sleepy && moodState != .sleepy
        var state = DayRhythm.restingState(for: moodState, at: clock(), lastTouched: lastTouched,
                                           enabled: preferences.keepsHours)
        // Out of strength along with the Mac's battery.
        if isWeary, state == .idle { state = .bored }
        guard state != restingState else { return }
        restingState = state
        let dozesOff = state == .sleepy && moodState != .sleepy
        if dozesOff { onHandled?(.dozedOff) }
        // Each look has a shape of its own: going from one to the next, the body gives a wobble.
        defer {
            if !scene.isCarried, !isPerformingActivity, !isRoaming, !wasDozing { scene.playWobble(intensity: 0.5) }
        }
        if state == .sleepy {
            // A sleepy pet dozes off where it stands instead of wandering about.
            // Pausing also cancels any walk in progress and returns the scene to the resting state.
            setRoamingPaused(true)
        } else {
            setRoamingPaused(false)
            if !isRoaming && !isPerformingActivity && !scene.isCarried {
                scene.setState(state)
            }
        }
    }

    /// Someone did something to the pet. Dozing, it wakes up, with a yawn if `yawning`.
    func touched(yawning: Bool = false) {
        lastTouched = clock()
        let wasDozing = restingState == .sleepy && moodState != .sleepy
        applyRestingState()
        if wasDozing, yawning, restingState != .sleepy {
            playReaction(.yawning, duration: 1.6)
        }
    }

    /// A press on the pet. Poked too often in a row, it gets cross.
    private func poked(at time: TimeInterval) {
        touched(yawning: true)
        meeting?.poked()
        pokes.append(time)
        pokes.removeAll { time - $0 > Self.pokeSpan }
        guard pokes.count >= Self.pokesToAnnoy, scene.visualState != .annoyed else { return }
        pokes.removeAll()
        playReaction(.annoyed, duration: 1.8)
        onHandled?(.annoyed)
    }

    /// Shows a short one-off reaction (joy after a meal, a nap, …), then returns to the resting state.
    /// A walk in progress is cut short; the pet stays where it is until its next stroll.
    public func playReaction(_ state: PetVisualState, duration: TimeInterval, effect: (symbol: String, color: NSColor)? = nil) {
        // Being looked after wakes it; its own yawns and moods do not.
        if state != .yawning, state != .dizzy, state != .annoyed { touched() }
        cancelRoaming()
        isPerformingActivity = true
        scene.setState(state)
        if let effect { scene.emit(effect.symbol, color: effect.color) }
        requestActiveFrameRate(for: duration + 0.2)
        scheduleActivityTimer(after: duration) { [weak self] in
            self?.completeActivityStep()
        }
    }

    // MARK: - Eating

    /// A file about to be shown in the belly.
    struct Morsel {
        let id: UUID
        let picture: CGImage?
        let eatenAt: Date
        let duration: TimeInterval
    }

    /// Something to eat is held in front of it: it stops where it is, mouth wide open, until the
    /// file is let go or taken away.
    private func openMouth() {
        touched()
        cancelRoaming()
        isPerformingActivity = true
        scene.setState(.eating)
        scene.openBelly()
        requestActiveFrameRate(for: 0.4)
    }

    /// What it makes of a file being dragged about on the screen.
    enum FoodWatch { case none, seen, near }
    private(set) var food = FoodWatch.none
    /// The file being dragged is one it will not eat: it takes no more notice of it.
    private var foodTurnedDown = false
    private var foodLostAt: TimeInterval?
    let fileDrags = FileDragWatcher()
    /// How near a file has to come to be seen, and to have it open its mouth: from the middle of the
    /// body, in points, beyond the body's own half width.
    static let seesFoodWithin: CGFloat = 380
    static let opensMouthWithin: CGFloat = 110

    /// Watches a file being dragged about: from afar the pet stops and follows it with its eyes,
    /// and when it comes near, it opens its mouth.
    func updateFood(at time: TimeInterval, pointer: CGPoint, dragging: Bool, takingRoom: Bool = true) {
        if !dragging {
            foodTurnedDown = false
            guard food != .none else { return }
            // Let go: it may have been let go into its mouth, which the system tells a moment later.
            let lost = foodLostAt ?? time
            foodLostAt = lost
            if time - lost > 0.4 { loseInterest() }
            return
        }
        foodLostAt = nil
        guard !foodTurnedDown, !isHidden, !scene.isCarried, !spriteView.isPointerDown, !takingRoom || hasRoomForFiles?() ?? false else {
            if food != .none { loseInterest() }
            return
        }
        // Where several stand together it is meant for one of them only.
        let isMeant = nearestPet.map { $0(pointer) === self } ?? true
        // Not with its mouth full, or while it is upset.
        if food == .none, [PetVisualState.eating, .chewing, .dizzy, .annoyed].contains(scene.visualState) { return }
        let distance = foodDistance(to: pointer)
        // Once taken notice of, it has to go a bit further to be lost again.
        let sees = distance < Self.seesFoodWithin * (food == .none ? 1 : 1.15)
        let opens = isMeant && (distance < Self.opensMouthWithin * (food == .near ? 1.25 : 1) || spriteView.hasFilesOver)
        let next: FoodWatch = opens ? .near : sees ? .seen : .none
        guard next != food else { return }
        if next == .none { loseInterest(); return }
        food = next
        scene.watchesPointer = true
        if next == .near {
            openMouth()
        } else {
            touched()
            cancelRoaming()
            isPerformingActivity = true
            scene.setState(.idle)
        }
    }

    /// How far a place on the screen is from its body, roughly.
    func foodDistance(to point: CGPoint) -> CGFloat {
        let middle = CGPoint(x: window.frame.midX, y: window.frame.minY + window.frame.height * 0.27)
        return hypot(point.x - middle.x, point.y - middle.y) - window.frame.width * 0.3
    }

    /// Who gets what is let go at this point of its window, and where that is in theirs. Its window
    /// is larger than it is, and may lie over another pet.
    private func taker(at point: CGPoint) -> (PetWindowController, CGPoint) {
        let place = window.convertPoint(toScreen: point)
        guard let other = nearestPet?(place), other !== self else { return (self, point) }
        return (other, other.window.convertPoint(fromScreen: place))
    }

    private func loseInterest() {
        food = .none
        foodLostAt = nil
        scene.watchesPointer = false
        // Unless something else has begun meanwhile, which ends by itself.
        if scene.visualState == .eating || scene.visualState == .idle { completeActivityStep() }
    }

    private func turnDownFood() {
        foodTurnedDown = true
        if food != .none { loseInterest() }
    }

    private func shutMouth() {
        guard scene.visualState == .eating else { return }
        completeActivityStep()
    }

    /// Eats what was let go at `point` of the window: in through the mouth one after the other,
    /// then it chews for a while, unless they are only passing through.
    func swallow(_ morsels: [Morsel], at point: CGPoint, chewing: Bool = true) {
        guard !morsels.isEmpty else { return }
        food = .none
        scene.watchesPointer = false
        for (index, morsel) in morsels.enumerated() {
            let delay = Double(index) * Belly.gap
            scene.swallow(id: morsel.id, picture: morsel.picture, atWindow: point, eatenAt: morsel.eatenAt,
                          duration: morsel.duration, delay: delay)
            // Each one goes down with a gulp.
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + Belly.intakeTime) { [weak self] in
                self?.scene.playWobble(intensity: 0.8)
                self?.onSound?(.squish)
            }
        }
        let time = Double(morsels.count - 1) * Belly.gap + Belly.intakeTime + 0.08
        playReaction(.eating, duration: time + 0.3)
        guard chewing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
            // Unless something else has come up, such as being picked up.
            guard let self, self.scene.visualState == .eating else { return }
            self.playReaction(.chewing, duration: 1.9)
        }
    }

    /// Lets a file out again.
    func spitOut(_ id: UUID) {
        playReaction(.eating, duration: Belly.exitTime)
        scene.belly.spitOut(id)
        scene.playWobble(intensity: 0.9)
        onSound?(.lift)
    }

    /// Something it holds is taken hold of and pulled out of it.
    private func pullOut(_ id: UUID) -> PetSpriteView.Pull? {
        guard let look = scene.belly.look(of: id), let files = onPulled?(id), !files.isEmpty else { return nil }
        scene.belly.setAway(true, id)
        playReaction(.eating, duration: 0.5)
        scene.playWobble(intensity: 0.9)
        onSound?(.lift)
        return .init(id: id, files: files, picture: look.picture, size: look.size)
    }

    /// How long it takes for as many files to have gone down.
    static func swallowingTime(_ count: Int) -> TimeInterval {
        Double(max(count - 1, 0)) * Belly.gap + Belly.intakeTime + Belly.sinkTime
    }

    /// Files are on their way to where they are sent: off they fly.
    func sendOff(_ ids: [UUID]) {
        for id in ids { scene.belly.sendOff(id) }
        onSound?(.lift)
        guard !scene.isCarried else { return }
        playReaction(.happy, duration: 1.0, effect: ("paperplane.fill", NSColor(hex: "#5AB8FF")!))
    }

    /// A file is digested: nothing is left of it, and up comes a little wind.
    func finishDigesting(_ id: UUID) {
        scene.belly.finish(id)
        guard !isRoaming, !scene.isCarried, !isPerformingActivity else { return }
        playReaction(.happy, duration: 1.0, effect: ("bubble.left.fill", NSColor(hex: "#BFF3DF")!))
    }

    // MARK: - Company

    /// Its body's place on the screen.
    var bodyFrame: CGRect {
        let frame = window.frame, insets = window.bodyInsets
        return CGRect(x: frame.minX + insets.left, y: frame.minY + insets.bottom,
                      width: frame.width - insets.left - insets.right, height: frame.height - insets.top - insets.bottom)
    }
    var isOut: Bool { !isHidden }
    /// Whether it is just standing about, and may move of its own accord.
    var isFree: Bool { isIdle && climber.perch == nil && isRoamingEnabled && !roamingPaused && preferences.visits && meeting == nil }
    /// Whether nothing is going on with it.
    var isIdle: Bool {
        !isHidden && !isRoaming && !isPerformingActivity && !scene.isCarried && slideSpeed == nil && food == .none
            && !spriteView.isPointerDown && !scene.isMovingByItself && !climber.isInTheAir
    }
    /// Whether it may move out of another one's place.
    var mayStepAside: Bool { isIdle && !roamingPaused && meeting == nil && question == nil && spriteView.pulled == nil }

    /// Another one has run into it, hard: off it goes, and where it stops it stays.
    func knocked(by speed: Double) {
        // Asking something, or being fed, it goes on with that.
        if question == nil, food == .none, !spriteView.isPointerDown {
            cancelRoaming()
            scheduleRoam(after: 3)
        }
        scene.knock(by: speed)
        onSound?(.land)
    }

    /// Takes part in a visit, which from now on says what it does, until it leaves or is called away.
    func join(_ meeting: Meeting) {
        cancelRoaming()
        self.meeting = meeting
        isPerformingActivity = true
    }

    /// Goes along the ground until its window's left edge is at `x`.
    func walk(to x: CGFloat, then arrival: @escaping () -> Void) {
        onArrival = arrival
        startMovement(to: CGPoint(x: x, y: window.frame.minY), returningHome: false)
    }

    /// The visit is over.
    func leave(goingHome: Bool) {
        meeting = nil
        onArrival = nil
        isRoaming = false
        roamTarget = nil
        scene.look(towards: nil)
        if goingHome, abs(homeOrigin.x - window.frame.minX) > 18 {
            startMovement(to: homeOrigin, returningHome: true)
        } else {
            completeActivityStep()
        }
    }

    // MARK: - Feeling the Mac

    /// The battery is nearly empty, the Mac is hard at work, or its disk is full.
    private var isWeary = false
    private var isHot = false

    func feel(weary: Bool, hot: Bool, stuffed: Bool) {
        if hot != isHot {
            isHot = hot
            scene.sweats = hot
        }
        if stuffed != scene.isStuffed {
            let feet = bodyFrame.minY, sits = climber.perch != nil
            scene.setStuffed(stuffed)
            window.bodyInsets = scene.bodyInsets
            // It is as low as before; being wider, it may have to make room for itself at the screen's edge.
            window.setFrameOrigin(CGPoint(x: window.frame.minX, y: originY(standingAt: feet)))
            if !sits, !scene.isCarried, !isRoaming, meeting == nil { homeOrigin = window.frame.origin }
        }
        if weary != isWeary {
            isWeary = weary
            applyRestingState()
        }
    }

    // MARK: - On other windows

    var visibleFrame: CGRect? { window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame }
    /// Where it lives: on the ground, whatever it is sitting on at the moment.
    var home: CGPoint { homeOrigin }
    var canLeap: Bool { !isHidden && !scene.isCarried && food == .none && question == nil && meeting == nil && !spriteView.isPointerDown }

    /// Where its window has its lower edge when its feet are at `y`.
    func originY(standingAt y: CGFloat) -> CGFloat { y - window.bodyInsets.bottom }

    /// Where its window has its lower edge when it stands on the ground that is the same for all;
    /// `nil` if the ground is wherever it is put down.
    var fixedGround: CGFloat? {
        guard preferences.groundIsFixed, let visible = visibleFrame else { return nil }
        let feet = min(visible.minY + visible.height * preferences.groundHeight, visible.maxY - bodyFrame.height)
        return originY(standingAt: feet).rounded()
    }

    /// The ground may have been moved, or it may not be standing on it.
    private func standOnTheGround(falling: Bool = false) {
        guard let ground = fixedGround else { return }
        homeOrigin.y = ground
        persistHomeOrigin()
        guard climber.perch == nil, !scene.isCarried, window.frame.minY != ground else { return }
        cancelRoaming()
        if falling, window.frame.minY > ground + 8 { return drop(to: ground) }
        climber.letGo()
        window.setFrameOrigin(CGPoint(x: window.frame.minX, y: ground))
        scheduleRoam(after: 2.5)
    }

    /// In mid-air with nothing under it: down it goes, along with the way it was thrown.
    private func drop(to ground: CGFloat, velocity: CGVector = .zero, dizzy: Bool = false) {
        isPerformingActivity = true
        requestActiveFrameRate(for: 2)
        climber.drop(to: ground, velocity: velocity) { [weak self] speed in
            guard let self else { return }
            self.isPerformingActivity = false
            self.homeOrigin = self.window.frame.origin
            self.persistHomeOrigin()
            self.scene.playWobble(intensity: 1.2)
            self.onSound?(.land)
            // It slides on.
            if abs(speed.dx) > 60 { self.scene.knock(by: Double(speed.dx / max(self.bodyFrame.height, 1)), up: 0) }
            if dizzy {
                self.playReaction(.dizzy, duration: 2.4)
                self.onHandled?(.dizzied)
            } else {
                self.scene.setState(self.restingState)
                self.scheduleRoam(after: 2.5)
            }
        }
    }

    /// Carried along with what it sits on.
    func shift(by step: CGVector) {
        roamTarget?.x += step.dx
        window.setFrameOrigin(CGPoint(x: window.frame.minX + step.dx, y: window.frame.minY + step.dy))
    }

    /// Off the ground: until it has landed it does nothing else.
    func beginLeap(for duration: TimeInterval) {
        cancelRoaming()
        isPerformingActivity = true
        if climber.perch == nil { scene.setState(.carried) }
        requestActiveFrameRate(for: duration)
    }

    func landed(falling: Bool) {
        scene.playWobble(intensity: falling ? 1.2 : 0.8)
        if falling { onSound?(.land) }
        guard question == nil, meeting == nil, !scene.isCarried else { return }
        completeActivityStep()
    }

    /// Without anyone seeing it get there.
    private func goHomeAtOnce() {
        guard climber.perch != nil || climber.isInTheAir else { return }
        climber.letGo()
        window.setFrameOrigin(homeOrigin)
    }

    // MARK: - Asking

    /// What came of a question: the number of the answer, that nobody answered, or that something
    /// else came up and it may be asked again.
    enum Reply: Equatable { case answer(Int), ignored, interrupted }
    private struct Question {
        let id = UUID()
        let reply: (Reply) -> Void
    }
    private var question: Question?
    var isAsking: Bool { question != nil }
    /// Left alone this long, it takes it that all is to stay as it is.
    static let asksFor: TimeInterval = 60

    /// Holds something in its mouth and asks about it.
    func ask(_ title: String, detail: String, holding picture: CGImage?, answers: [(title: String, isDestructive: Bool)],
             reply: @escaping (Reply) -> Void) {
        touched()
        cancelRoaming()
        isPerformingActivity = true
        let question = Question(reply: reply)
        self.question = question
        scene.setState(.idle)
        scene.holdInMouth(picture)
        scene.hop(by: 0, height: 0.12)
        onSound?(.lift)
        let options = answers.enumerated().map { index, answer in
            QuestionView.Answer(title: answer.title, isDestructive: answer.isDestructive) { [weak self] in self?.settle(question.id, .answer(index)) }
        }
        bubble.ask(QuestionView(title: title, detail: detail, answers: options), above: scene.speechAnchor, in: spriteView, windowLevel: window.level)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.asksFor) { [weak self] in self?.settle(question.id, .ignored) }
    }

    /// Answers the question it is asking, as its buttons do.
    func answer(_ index: Int) { if let question { settle(question.id, .answer(index)) } }

    private func settle(_ id: UUID, _ reply: Reply) {
        guard let question, question.id == id else { return }
        self.question = nil
        scene.holdInMouth(nil)
        bubble.close()
        completeActivityStep()
        question.reply(reply)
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
        climber.letGo()
        window.setFrameOrigin(origin)
        if let ground = fixedGround { window.setFrameOrigin(CGPoint(x: origin.x, y: ground)) }
        homeOrigin = window.frame.origin
        persistHomeOrigin()
        scheduleRoam(after: 2.5)
    }

    public func reconcileAfterScreenChange() {
        cancelRoaming()
        goHomeAtOnce()
        window.setFrameOrigin(window.frame.origin)
        if let ground = fixedGround { window.setFrameOrigin(CGPoint(x: window.frame.minX, y: ground)) }
        homeOrigin = window.frame.origin
        persistHomeOrigin()
        scheduleRoam(after: 2.5)
    }

    public func windowDidMove(_ notification: Notification) {
        onMove?(window.frame)
        if question != nil { cancelRoaming() }
        bubble.close()
    }

    public func windowDidChangeScreen(_ notification: Notification) {
        // The pictures of the screen were of the old display.
        (backdrop as? ScreenBackdropSource)?.restart()
    }

    static func boundedRoamTarget(
        home: CGPoint,
        requestedOffset: CGVector,
        visibleFrame: CGRect,
        windowSize: CGSize,
        bodyInsets: NSEdgeInsets = NSEdgeInsets(),
        radius: CGFloat = 160
    ) -> CGPoint {
        let offsetX = min(max(requestedOffset.dx, -radius), radius)
        return PetWindow.origin(nearest: CGPoint(x: home.x + offsetX, y: home.y), size: windowSize,
                                insets: bodyInsets, in: visibleFrame)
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
        case .colourDepth:
            // The glass is drawn from it every frame.
            break
        case .opacity:
            scene.setOpacity(preferences.opacity)
        case .refractionEnabled, .glassUsesScreenCapture:
            // Only a glass drawn from a picture of the screen asks for permission to take one.
            if preferences.refractionEnabled, showsScreen, readsTheScreen, !screenCaptureAllowed() {
                requestScreenCapture()
            }
            updateRefraction()
        case .showMessages:
            if !preferences.showMessages, question == nil { bubble.close() }
        case .keepsHours:
            applyRestingState()
        case .dressesUp:
            dressUp()
        case .groundIsFixed:
            standOnTheGround(falling: true)
        case .groundHeight:
            standOnTheGround()
        case .groundFriction:
            scene.glideFriction = SlimeBody.friction(for: preferences.groundFriction)
        case .climbs:
            if !preferences.climbs { climber.fall() }
        case .name, .job, .digestedFolderPath, .sendsCopies, .digestionTime, .isAway,
             .visits, .collides, .sensesMac, .asksAboutDownloads, .downloadsFolderPath, .activity, .roamRadius, .soundEnabled, .soundVolume, .clickSound, .needsRate, .careEnabled, .personality, .launchAtLogin:
            // Read the moment they are used, or handled somewhere else.
            break
        }
    }

    private func applyAlwaysOnTop() {
        window.level = preferences.alwaysOnTop ? PetWindow.alwaysOnTopLevel : .normal
    }

    // MARK: - Frame rate

    /// Runs at full frame rate for a while, for a quick movement that is not a walk or a drag.
    func requestActiveFrameRate(for duration: TimeInterval) {
        frameRateResetTask?.cancel()
        setPreferredFrameRate(Self.activeFrameRate)
        let task = DispatchWorkItem { [weak self] in
            self?.frameRateResetTask = nil
            self?.updateFrameRate()
        }
        frameRateResetTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: task)
    }

    /// The looks that move fast enough to need every frame; everything else is slow enough at half.
    private static let quickLooks: Set<PetVisualState> = [.walkLeft, .walkRight, .happy, .dizzy]

    public nonisolated func view(_ view: SKView, shouldRenderAtTime time: TimeInterval) -> Bool {
        MainActor.assumeIsolated { !scene.canWait() }
    }

    private func updateFrameRate() {
        // Asked for full frame rate for a while, it is not cut short by the button coming up or by
        // a new look: that made it stutter on its way down.
        let movingQuickly = frameRateResetTask != nil || isRoaming || spriteView.isPointerDown || scene.isCarried || Self.quickLooks.contains(scene.visualState)
        setPreferredFrameRate(movingQuickly ? Self.activeFrameRate : Self.restingFrameRate)
    }

    private func setPreferredFrameRate(_ frameRate: Int) {
        guard frameRate != framesPerSecond else { return }
        framesPerSecond = frameRate
        spriteView.preferredFramesPerSecond = frameRate
        displayLink?.preferredFrameRateRange = Self.frameRateRange(frameRate)
        backdrop?.setFrameRate(frameRate)
    }

    private static func frameRateRange(_ frameRate: Int) -> CAFrameRateRange {
        CAFrameRateRange(minimum: Float(frameRate), maximum: Float(frameRate), preferred: Float(frameRate))
    }

    // MARK: - Activity

    private func beginUserDrag(at point: CGPoint) {
        cancelRoaming()
        climber.letGo()
        strokes.reset()
        lastTouched = clock()
        slideSpeed = nil
        // Startled at being picked up; set before the lift, which a new look would cut short.
        scene.setState(.carried)
        scene.startCarry(at: point)
        onSound?(.lift)
    }

    private func endUserDrag() {
        let homeBefore = homeOrigin
        homeOrigin = window.frame.origin
        persistHomeOrigin()
        // Let go: it drops back onto the ground and lands with a wobble. The sound waits for the
        // short fall to be over. Shaken hard, it is dizzy for a while after.
        let dizzy = scene.wasShakenHard
        if let ground = fixedGround {
            homeOrigin.y = ground
            persistHomeOrigin()
            // Lying on it already it slides along, as it does on any ground.
            if abs(window.frame.minY - ground) > 2 { return letGo(above: ground, dizzy: dizzy, homeBefore: homeBefore) }
        }
        // Let go on the move, it is thrown: it slides on along the ground (see `updateSlide`).
        let thrown = scene.handVelocity.dx
        // A slime is thrown by its own physics, and moves the window as it goes (`slimeMoved`).
        if !scene.usesSlime, abs(thrown) >= Self.throwSpeed {
            slideSpeed = min(max(thrown, -2400), 2400)
            lastSlideTime = nil
            requestActiveFrameRate(for: 2)
        }
        applyRestingState()
        scene.endCarry { [weak self] in
            guard let self else { return }
            if dizzy {
                self.playReaction(.dizzy, duration: 2.4)
                self.onHandled?(.dizzied)
            } else if self.slideSpeed == nil {
                self.scene.setState(self.restingState)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.onSound?(.land)
        }
        if slideSpeed == nil { scheduleRoam(after: 2.5) }
        guard preferences.climbs, !dizzy, abs(thrown) < Self.throwSpeed else { return }
        climber.grab { [weak self] grabbed in
            // Set down on a window it lives where it did before: it needs somewhere to fall to.
            guard let self, grabbed else { return }
            self.homeOrigin = homeBefore
            self.persistHomeOrigin()
        }
    }

    /// Let go off the ground there is for all. It may have been put on a window; otherwise it falls.
    private func letGo(above ground: CGFloat, dizzy: Bool, homeBefore: CGPoint) {
        let hand = scene.handVelocity, height = max(bodyFrame.height, 1)
        let speed = CGVector(dx: min(max(hand.dx * PetScene.throwShare, -height * 10), height * 10),
                             dy: min(max(hand.dy * PetScene.throwShare, -1200), 1200))
        isPerformingActivity = true
        scene.endCarry(throwing: false)
        let fall = { [weak self] in
            // Picked up again meanwhile, it is up to that hand.
            guard let self, !self.scene.isCarried, self.climber.perch == nil else { return }
            guard self.window.frame.minY < ground else { return self.drop(to: ground, velocity: speed, dizzy: dizzy) }
            // From below it hops up.
            self.isPerformingActivity = false
            self.scene.setState(self.restingState)
            self.climber.jumpOver(to: self.window.frame.minX, y: ground, height: 0)
            self.scheduleRoam(after: 2.5)
        }
        guard preferences.climbs, !dizzy, abs(hand.dx) < Self.throwSpeed else { return fall() }
        climber.grab { [weak self] grabbed in
            guard let self, grabbed else { return fall() }
            self.homeOrigin = CGPoint(x: homeBefore.x, y: ground)
            self.persistHomeOrigin()
            self.isPerformingActivity = false
            self.scene.setState(self.restingState)
            self.scene.playWobble(intensity: 0.8)
            self.onSound?(.land)
            self.scheduleRoam(after: 2.5)
        }
    }

    /// For checking what being carried looks like without a mouse: picks the pet up where a hand
    /// would, shakes it left and right, holds still while it settles, and lets go. The same code
    /// path as a real drag, only the movement comes from a timer.
    public func demoCarry() {
        let start = window.frame.origin
        let grab = NSPoint(x: window.frame.width / 2, y: window.frame.height * 0.62)
        beginUserDrag(at: grab)
        var step = 0
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                step += 1
                let time = CGFloat(step) / 120
                // Three shakes in 1.2 s that fade out, then 1.2 s of holding still.
                let shake = time < 1.2 ? sin(time * 5 * .pi) * (1 - time / 1.4) * 55 : 0
                self.window.setFrameOrigin(NSPoint(x: start.x + shake, y: start.y))
                if step >= 312 {
                    timer.invalidate()
                    self.endUserDrag()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// For checking what being thrown looks like without a mouse: picks the pet up, swings it
    /// quickly towards the roomier side of the screen and lets go mid-swing.
    public func demoThrow(from height: CGFloat = 0) {
        guard let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let way: CGFloat = window.frame.midX > visible.midX ? -1 : 1
        beginUserDrag(at: NSPoint(x: window.frame.width / 2, y: window.frame.height * 0.62))
        if height > 0 { window.setFrameOrigin(NSPoint(x: window.frame.minX, y: window.frame.minY + height)) }
        var step = 0
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                step += 1
                // Held still a moment, then a quick swing, let go while still moving.
                if step > 20 {
                    self.window.setFrameOrigin(NSPoint(x: self.window.frame.minX + way * CGFloat(step - 20) * 2.5,
                                                       y: self.window.frame.minY))
                }
                if step >= 32 {
                    timer.invalidate()
                    self.endUserDrag()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// For checking what getting about looks like: strolls `distance` points to one side (towards
    /// the roomier side of the screen) and back, as when it roams by itself.
    public func demoRoam(distance: CGFloat = 130) {
        guard let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let way: CGFloat = window.frame.midX > visible.midX ? -1 : 1
        cancelRoaming()
        isPerformingActivity = true
        startMovement(to: CGPoint(x: homeOrigin.x + way * distance, y: homeOrigin.y), returningHome: false)
    }

    /// For checking what being petted looks like without a mouse: a make-believe pointer strokes
    /// back and forth over the middle of the body for three seconds. The same code path as a real
    /// pointer, only the pointer's place comes from a timer.
    public func demoPetting() {
        pointerIsMadeUp = true
        roamingPaused = true
        cancelRoaming()
        var step = 0
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                step += 1
                let frame = self.window.frame
                let across = sin(CGFloat(step) / 30 * 2.4 * .pi) * frame.width * 0.2
                let pointer = CGPoint(x: frame.midX + across, y: frame.minY + frame.height * 0.35)
                self.updatePetting(at: CACurrentMediaTime(), pointer: pointer, buttonDown: false)
                if step >= 90 {
                    timer.invalidate()
                    self.pointerIsMadeUp = false
                    self.roamingPaused = false
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func persistHomeOrigin() {
        preferences.savedOrigin = homeOrigin
    }

    private func scheduleRoam(after delay: TimeInterval? = nil) {
        // The timer is the one ending what it is doing just now, which goes on to schedule the
        // next stroll itself: cancelling it would leave the pet stuck in that look.
        guard !isPerformingActivity, slideSpeed == nil else { return }
        roamTimer?.invalidate()
        roamTimer = nil
        guard isRoamingEnabled, !roamingPaused, !isHidden, !isRoaming, !isPerformingActivity else { return }
        // The more active the pet, the sooner it starts something.
        let interval = delay ?? max(2, Double.random(in: 4.5...10.5) / preferences.activity
            * DayRhythm.restfulness(at: clock(), enabled: preferences.keepsHours) * Self.patience(among: crowd())
            // With the Mac hard at work or short of power, it does not take up more of either.
            * (isHot || isWeary ? 2 : 1))
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.beginActivityBurst() }
        }
        RunLoop.main.add(timer, forMode: .common)
        roamTimer = timer
    }

    /// How many times longer each waits before starting something where there are several: otherwise
    /// something would be moving all the time, which is restless to look at and keeps the Mac busy.
    static func patience(among count: Int) -> Double { 1 + 0.75 * Double(max(count, 1) - 1) }

    private func beginActivityBurst() {
        guard isRoamingEnabled, !roamingPaused, !isRoaming, !isPerformingActivity else { return }
        // Still sliding along, or falling.
        guard !scene.isMovingByItself, !climber.isInTheAir else { return scheduleRoam(after: 1) }
        if climber.perch != nil {
            // It does not stay up there for good.
            if Double.random(in: 0..<1) < 0.25 { return climber.getDown() }
        } else if preferences.climbs, restingState == .idle, Double.random(in: 0..<1) < 0.25 {
            climber.climb(within: CGFloat(preferences.roamRadius) * 1.5) { [weak self] started in
                guard let self, !started, self.isRoamingEnabled, !self.roamingPaused, self.isIdle, self.meeting == nil else { return }
                self.findSomethingToDo()
            }
            return
        }
        findSomethingToDo()
    }

    private func findSomethingToDo() {
        if onSeeksCompany?() == true { return }
        activitiesRemaining = Int.random(in: 1...2)
        beginNextActivity()
    }

    private func beginNextActivity() {
        guard isRoamingEnabled, !roamingPaused, activitiesRemaining > 0 else {
            finishActivityBurst()
            return
        }
        isPerformingActivity = true
        // Tired in the evening, it yawns now and then instead.
        if Double.random(in: 0..<1) < DayRhythm.yawnChance(at: clock(), enabled: preferences.keepsHours) {
            scene.setState(.yawning)
            scheduleActivityTimer(after: 1.6) { [weak self] in self?.completeActivityStep() }
            return
        }
        let choice = Int.random(in: 0..<100)
        if choice < 40 {
            beginRoam()
            return
        }
        if choice >= 88 {
            // A soft body's way of fidgeting: it simply wobbles where it stands.
            scene.playWobble(intensity: 0.8)
            scheduleActivityTimer(after: 0.9) { [weak self] in
                self?.completeActivityStep()
            }
            return
        }

        // A pet that is hungry, bored or unwell sighs instead of hopping for joy.
        let cheerful = restingState == .idle
        let duration: TimeInterval
        switch choice {
        case 40..<56:
            if cheerful {
                scene.setState(.happy)
                duration = 1.15
            } else {
                duration = scene.sigh()
            }
        case 56..<74:
            duration = 2.4
            scene.lookAround(duration: duration)
        default:
            duration = scene.stretch()
        }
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
        var direction: CGFloat = Bool.random() ? 1 : -1
        // Curious about the pointer when it is about: more often than not it heads that way.
        let cursor = NSEvent.mouseLocation
        let across = cursor.x - window.frame.midX
        if visible.contains(cursor), abs(across) > window.frame.width / 2, abs(across) < radius * 2.5,
           Double.random(in: 0..<1) < 0.65 {
            direction = across > 0 ? 1 : -1
        }
        let requested = CGVector(
            dx: direction * CGFloat.random(in: radius * 0.45...radius),
            dy: 0
        )
        let target = Self.boundedRoamTarget(
            home: climber.perch == nil ? homeOrigin : window.frame.origin,
            requestedOffset: requested,
            visibleFrame: visible,
            windowSize: window.frame.size,
            bodyInsets: window.bodyInsets,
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
        bumper.passes = false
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
        slimeHops = 0
        hopsAllowed = max(40, Int(distance / (window.frame.height * 0.2) * 2))
        if scene.usesSlime {
            // It hops along (`updateRoaming`), looking the way it is going.
            scene.setState(restingState)
            scene.look(towards: target.x < current.x ? -1 : 1)
        } else {
            scene.setState(target.x < current.x ? .walkLeft : .walkRight)
        }
    }

    // MARK: - Slime

    /// The slime has moved itself `points` along the ground: the window follows, as far as the
    /// screen allows. Returns how far it went.
    private func slimeMoved(by points: CGFloat) -> CGFloat {
        guard let (low, high) = groundRange else { return 0 }
        // Kept to a fraction of a point here: the window itself only goes to whole points, and the
        // slime moves a fraction of one in a frame as it comes to a stop.
        let shown = window.frame.minX
        let x = slimeX.flatMap { abs($0 - shown) < 1 ? $0 : nil } ?? shown
        let next = bumper.stop(from: x, to: min(max(x + points, min(low, x)), max(high, x)))
        slimeX = next
        guard next != x else { return 0 }
        // Moving a window costs as much as working out the body: not for less than a point.
        if next.rounded() != shown { window.setFrameOrigin(NSPoint(x: next.rounded(), y: window.frame.minY)) }
        if isRoaming {
            roamPosition = window.frame.origin
        } else if !scene.isCarried, !isPerformingActivity, climber.perch == nil, !climber.isInTheAir, abs(points) > 0.3 {
            // On slippery ground it goes on for longer than a throw was given.
            let now = CACurrentMediaTime()
            if now - lastSlideFrames > 0.4 {
                lastSlideFrames = now
                requestActiveFrameRate(for: 0.8)
            }
            // Thrown: wherever it comes to rest is its new place.
            homeOrigin = window.frame.origin
            slideSettleWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.scene.isCarried, !self.climber.isInTheAir, self.climber.perch == nil else { return }
                self.homeOrigin = self.window.frame.origin
                self.persistHomeOrigin()
                self.scheduleRoam(after: 2.5)
            }
            slideSettleWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
        return next - x
    }

    /// Where the pet's window may go along the screen (its left edge), as far as it moves itself.
    var groundRange: (CGFloat, CGFloat)? {
        if let range = climber.range { return range }
        guard let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return nil }
        return PetWindow.horizontalRange(size: window.frame.size, insets: window.bodyInsets, in: visible)
    }

    private var lastSlideFrames: TimeInterval = 0

    /// Hops taken on the present stroll, to give up on one that gets nowhere.
    private var slimeHops = 0
    private var hopsAllowed = 40

    /// One step of hopping towards the roaming target: another hop as soon as it has found its
    /// feet after the last, until it is there.
    private func updateSlimeRoaming(target: CGPoint) {
        guard !climber.isInTheAir else { return }
        // A target past where it can go (by the edge of the screen) would never be reached.
        let goal = groundRange.map { min(max(target.x, $0.0), $0.1) } ?? target.x
        let remaining = goal - window.frame.minX
        let hopLength = window.frame.height * 0.2
        // Beside another one it goes all the way, so as not to leave a gap.
        let arrived = abs(remaining) < 3 || (onArrival == nil && abs(remaining) < hopLength * 0.35 && !scene.isMovingByItself)
        if arrived || (slimeHops > hopsAllowed && !scene.isMovingByItself) {
            slimeHops = 0
            reachedRoamTarget(at: window.frame.origin)
            return
        }
        guard !scene.isMovingByItself else { return }
        switch bumper.way(to: goal, hop: hopLength) {
        case .clear: break
        case .over(let place) where onArrival != nil || isReturningHome || Bool.random():
            return climber.jumpOver(to: place, height: bumper.height(to: place))
        case _ where onArrival != nil:
            // Expected somewhere, it gets there.
            bumper.passes = true
        default:
            if isReturningHome, climber.perch == nil {
                // Someone else is standing there now: this will do as well.
                homeOrigin = window.frame.origin
                persistHomeOrigin()
            }
            slimeHops = 0
            return reachedRoamTarget(at: window.frame.origin)
        }
        slimeHops += 1
        let length = min(abs(remaining), hopLength * CGFloat.random(in: 0.8...1.1))
        scene.hop(by: remaining > 0 ? length : -length, height: Double.random(in: 0.11...0.16))
    }

    @objc private func displayLinkDidFire(_ displayLink: CADisplayLink) {
        climber.update(at: displayLink.timestamp, buttonDown: NSEvent.pressedMouseButtons & 1 != 0)
        updateRoaming(at: displayLink.timestamp)
        bumper.update(at: displayLink.timestamp)
        updateSlide(at: displayLink.timestamp)
        if !pointerIsMadeUp {
            let buttonDown = NSEvent.pressedMouseButtons & 1 != 0
            updateFood(at: displayLink.timestamp, pointer: NSEvent.mouseLocation,
                       dragging: fileDrags.isDragging(buttonDown: buttonDown, ownPress: spriteView.isPointerDown, at: displayLink.timestamp),
                       takingRoom: fileDrags.hasFiles)
        }
        updateMousePassThrough()
        if !pointerIsMadeUp {
            updatePetting(at: displayLink.timestamp, pointer: NSEvent.mouseLocation,
                          buttonDown: NSEvent.pressedMouseButtons != 0)
        }
    }

    // MARK: - Thrown

    /// How quickly a thrown pet slows down: its speed falls to a third in about a third of a second.
    static let slideFriction: CGFloat = 3.2

    /// One step of a slide along the ground from `x`, at `speed`, between `low` and `high`: it
    /// slows down, and bounces back off either end, losing most of its speed.
    static func slideStep(x: CGFloat, speed: CGFloat, step: CGFloat, low: CGFloat, high: CGFloat)
        -> (x: CGFloat, speed: CGFloat, bounced: Bool) {
        var x = x + speed * step
        var speed = speed * exp(-slideFriction * step)
        var bounced = false
        if x < low || x > high {
            x = min(max(x, low), high)
            speed = -speed * 0.4
            bounced = true
        }
        return (x, speed, bounced)
    }

    /// Moves a thrown pet on along the ground, until it comes to a stop.
    func updateSlide(at time: TimeInterval) {
        guard let speed = slideSpeed else { return }
        guard let previous = lastSlideTime else {
            lastSlideTime = time
            return
        }
        lastSlideTime = time
        let step = CGFloat(min(max(time - previous, 0), 1.0 / 30))
        guard step > 0, let (low, high) = groundRange else { return }
        let next = Self.slideStep(x: window.frame.minX, speed: speed, step: step, low: low, high: high)
        window.setFrameOrigin(NSPoint(x: next.x, y: window.frame.minY))
        if next.bounced {
            scene.playWobble(intensity: min(abs(speed) / 900, 1.2))
            onSound?(.land)
        }
        if abs(next.speed) < 25 {
            endSlide()
        } else {
            slideSpeed = next.speed
            requestActiveFrameRate(for: 0.3)
        }
    }

    private func endSlide() {
        slideSpeed = nil
        lastSlideTime = nil
        homeOrigin = window.frame.origin
        persistHomeOrigin()
        if !isPerformingActivity { scene.setState(restingState) }
        scheduleRoam(after: 2.5)
    }

    // MARK: - Petting

    /// Watches for the pointer stroking back and forth over the body, no button down. The body
    /// gives under each stroke; a few in a row and the pet is being petted, which it enjoys for as
    /// long as it goes on.
    /// `pointer` is where the pointer is on the screen.
    func updatePetting(at time: TimeInterval, pointer screenPoint: CGPoint, buttonDown: Bool) {
        guard !isHidden, !spriteView.isPointerDown, !scene.isCarried, !buttonDown,
              window.frame.contains(screenPoint) else {
            strokes.reset()
            return
        }
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        guard scene.isOpaque(at: scene.convertPoint(fromView: windowPoint)) else {
            strokes.reset()
            return
        }
        let travel = max(window.frame.width * 0.12, 8)
        guard strokes.add(x: screenPoint.x, at: time, travel: travel) else { return }
        scene.stroke(at: windowPoint)
        guard strokes.recentTurns >= Self.pettingTurns else { return }
        touched()
        pet(at: time)
    }

    /// Being petted: it shows it, and goes on showing it while the stroking goes on.
    private func pet(at time: TimeInterval) {
        if scene.visualState == .petted {
            // Still being stroked: it goes on enjoying it, and now and then another heart rises.
            scheduleActivityTimer(after: 1.4) { [weak self] in self?.completeActivityStep() }
            requestActiveFrameRate(for: 1.6)
            if time - lastPettingHeartsAt > 0.9 {
                lastPettingHeartsAt = time
                let effect = CareAction.feed.effect
                scene.emit(effect.symbol, color: effect.color, count: 2)
            }
            return
        }
        lastPettingHeartsAt = time
        playReaction(.petted, duration: 1.6, effect: CareAction.feed.effect)
        onHandled?(.petted)
    }

    private func isBody(at screenPoint: CGPoint) -> Bool {
        window.frame.contains(screenPoint)
            && scene.isOpaque(at: scene.convertPoint(fromView: window.convertPoint(fromScreen: screenPoint)))
    }

    private func updateMousePassThrough() {
        let ignores: Bool
        if spriteView.pulled != nil {
            // Out of the way of what is behind the window, but for the body: let go there, it goes back in.
            ignores = !isBody(at: NSEvent.mouseLocation)
        } else if spriteView.shouldKeepReceivingMouseEvents {
            ignores = false
        } else if food == .seen, let nearestPet, nearestPet(NSEvent.mouseLocation) !== self {
            // Meant for another one, whose body its window may lie over.
            ignores = true
        } else if spriteView.hasFilesOver || food == .near {
            // Anywhere near will do while a file is held out to it: the body itself is small. Set
            // before the pointer gets here, so that the window is sure to be offered the file.
            ignores = false
        } else {
            ignores = !isBody(at: NSEvent.mouseLocation)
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

        if scene.usesSlime {
            updateSlimeRoaming(target: target)
            return
        }
        let step = Self.nextRoamStep(
            origin: position,
            velocity: roamVelocity,
            target: target,
            deltaTime: currentTime - previousTime
        )
        roamPosition = step.origin
        roamVelocity = step.velocity
        window.setFrameOrigin(step.origin)

        if step.reachedTarget { reachedRoamTarget(at: step.origin) }
    }

    private func reachedRoamTarget(at origin: CGPoint) {
        isRoaming = false
        bumper.passes = false
        roamTarget = nil
        roamPosition = nil
        roamVelocity = .zero
        lastRoamUpdateTime = nil
        if let onArrival {
            self.onArrival = nil
            onArrival()
        } else if isReturningHome || climber.perch != nil {
            isReturningHome = false
            completeActivityStep()
            // Back home: it lands with a wobble (a slime's own landing is wobble enough).
            if !scene.usesSlime { scene.playWobble(intensity: 0.7) }
        } else {
            scene.setState(restingState)
            if !scene.usesSlime { scene.playWobble(intensity: 0.5) }
            // It stays a moment where it got to, and sometimes looks about, before heading back.
            let pause = Double.random(in: 0.5...1.9)
            if pause > 1.2 { scene.lookAround(duration: pause - 0.15) }
            scheduleActivityTimer(after: pause) { [weak self] in
                self?.startMovement(to: self?.homeOrigin ?? origin, returningHome: true)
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
        bumper.passes = false
        isReturningHome = false
        isPerformingActivity = false
        activitiesRemaining = 0
        roamTarget = nil
        roamPosition = nil
        roamVelocity = .zero
        lastRoamUpdateTime = nil
        scene.setState(restingState)
        onArrival = nil
        let left = meeting
        meeting = nil
        left?.broken(by: self)
        if let question {
            self.question = nil
            scene.holdInMouth(nil)
            bubble.close()
            question.reply(.interrupted)
        }
    }

    private static func restoredOrigin(size: NSSize, preferences: PetPreferences) -> CGPoint {
        if let saved = preferences.savedOrigin { return saved }
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        return CGPoint(x: visible.maxX - size.width - 70, y: visible.minY + 54)
    }
}
