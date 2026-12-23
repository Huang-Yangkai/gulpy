import AppKit

/// Has a pet sit on top of other apps' windows: leap up, go along with the window when it is moved,
/// and fall when it is gone.
@MainActor
final class Climber {
    unowned let pet: PetWindowController
    let lookout = WindowLookout()
    /// The ledge it is sitting on, as it was at the last look.
    private(set) var perch: Ledge?
    /// Where others are, to leave them their room.
    var taken: () -> [CGRect] = { [] }
    /// It lost its hold and is on its way down.
    var onFall: (() -> Void)?

    private struct Leap {
        let from: CGPoint
        let to: CGPoint
        /// Falling, it goes straight down, ever faster; otherwise in an arc.
        let isFall: Bool
        let duration: TimeInterval
        /// How high it goes at the least, on its way.
        var clears: CGFloat = 0
        var start: TimeInterval?
        let landed: () -> Void
    }
    private var leap: Leap?
    /// Let go in mid-air, falling to the ground with whatever speed the hand gave it.
    private struct Drop {
        var velocity: CGVector
        let ground: CGFloat
        var last: TimeInterval?
        let landed: (CGVector) -> Void
    }
    private var drop: Drop?
    var isInTheAir: Bool { leap != nil || drop != nil }
    /// Where its body will be once it has landed; `nil` while it is not in the air.
    var landing: CGRect? {
        if let drop { return pet.bodyFrame.offsetBy(dx: 0, dy: drop.ground - pet.window.frame.minY) }
        return leap.map { pet.bodyFrame.offsetBy(dx: $0.to.x - pet.window.frame.minX, dy: $0.to.y - pet.window.frame.minY) }
    }

    private var isLooking = false
    private var lastLook: TimeInterval = 0
    /// Until when the window is looked at every frame: it has just been moved.
    private var movingUntil: TimeInterval = 0
    private var now: TimeInterval = 0

    /// Between two looks at a window nobody is touching.
    static let glance: TimeInterval = 0.25
    /// Let go by hand with its feet this close to a window's edge, it takes hold.
    static let grabs: CGFloat = 30
    static let gravity: CGFloat = 2600

    init(pet: PetWindowController) { self.pet = pet }

    // MARK: - Every frame

    func update(at time: TimeInterval, buttonDown: Bool) {
        now = time
        if leap != nil { updateLeap(at: time) }
        if drop != nil { updateDrop(at: time) }
        guard perch != nil, !isLooking else { return }
        // Windows are moved with the button down, mostly: then it holds on tight.
        let wait = buttonDown || time < movingUntil ? 0 : Self.glance
        guard time - lastLook >= wait else { return }
        lastLook = time
        isLooking = true
        lookout.look { [weak self] windows in
            self?.isLooking = false
            self?.follow(windows)
        }
    }

    /// Goes along with the window, or falls if it is gone, covered, or without room on top.
    func follow(_ windows: [ScreenWindow]) {
        guard let perch, let visible = pet.visibleFrame else { return }
        let ledges = Ledge.all(among: windows, in: visible, for: pet.bodyFrame.size).filter { $0.window == perch.window }
        guard let frame = ledges.first?.frame else { return fall() }
        let step = CGVector(dx: frame.minX - perch.frame.minX, dy: frame.maxY - perch.frame.maxY)
        // Still on its way up, it is where it is going to that counts.
        let ahead = leap.map { $0.to.x - pet.window.frame.minX } ?? 0
        let middle = pet.bodyFrame.midX + ahead + step.dx
        guard let ledge = ledges.first(where: { $0.range.contains(middle) }) else { return fall() }
        self.perch = ledge
        guard step != .zero else { return }
        movingUntil = now + 0.6
        pet.requestActiveFrameRate(for: 0.8)
        guard let old = leap else { return pet.shift(by: step) }
        leap = Leap(from: old.from, to: CGPoint(x: old.to.x + step.dx, y: old.to.y + step.dy), isFall: old.isFall,
                    duration: old.duration, clears: old.clears, start: old.start, landed: old.landed)
    }

    private func updateLeap(at time: TimeInterval) {
        guard var leap else { return }
        let start = leap.start ?? time
        leap.start = start
        self.leap = leap
        let t = CGFloat(min((time - start) / leap.duration, 1)), across = leap.to.x - leap.from.x, up = leap.to.y - leap.from.y
        let arc = leap.isFall ? 0 : max(pet.bodyFrame.height * 0.8, abs(up) * 0.2, leap.clears)
        let y = leap.isFall ? leap.from.y + up * t * t : leap.from.y + up * t + 4 * arc * t * (1 - t)
        pet.window.setFrameOrigin(CGPoint(x: (leap.from.x + across * t).rounded(), y: y.rounded()))
        guard t >= 1 else { return }
        self.leap = nil
        leap.landed()
    }

    private func updateDrop(at time: TimeInterval) {
        guard var drop else { return }
        let step = min(max(time - (drop.last ?? time), 0), 1.0 / 20)
        drop.last = time
        guard step > 0 else { return self.drop = drop }
        var place = pet.window.frame.origin
        place.x += drop.velocity.dx * step
        place.y += drop.velocity.dy * step - Self.gravity * step * step / 2
        drop.velocity.dy -= Self.gravity * step
        if let (low, high) = pet.groundRange, place.x < low || place.x > high {
            place.x = min(max(place.x, low), high)
            drop.velocity.dx *= -0.4
        }
        let isDown = place.y <= drop.ground
        self.drop = isDown ? nil : drop
        pet.window.setFrameOrigin(CGPoint(x: place.x, y: max(place.y, drop.ground)))
        // Stopped by the top of the screen it only goes down from there.
        if !isDown, pet.window.frame.minY < place.y - 1 { self.drop?.velocity.dy = min(drop.velocity.dy, 0) }
        if isDown { drop.landed(drop.velocity) }
    }

    /// Lets it fall to where its window's lower edge is at `ground`.
    func drop(to ground: CGFloat, velocity: CGVector, landed: @escaping (CGVector) -> Void) {
        guard perch == nil else { return }
        leap = nil
        drop = Drop(velocity: velocity, ground: ground, landed: landed)
    }

    // MARK: - Up and down

    /// Looks for a window to get onto; tells whether it is on its way.
    func climb(within reach: CGFloat, then started: @escaping (Bool) -> Void) {
        lookout.look { [weak self] windows in
            guard let self, self.perch == nil, !self.isInTheAir, self.pet.canLeap, let visible = self.pet.visibleFrame else { return started(false) }
            let body = self.pet.bodyFrame, others = self.taken()
            var spots: [(Ledge, CGFloat)] = []
            for ledge in Ledge.all(among: windows, in: visible, for: body.size) where ledge.y > body.minY + body.height * 0.3 {
                let low = ledge.range.lowerBound + body.width / 2, high = ledge.range.upperBound - body.width / 2
                // As near to right above as may be, a little further along if that is taken.
                let near = min(max(body.midX + .random(in: -1...1) * body.width, low), high)
                for x in [near, near - body.width * 1.2, near + body.width * 1.2] where x >= low && x <= high && abs(x - body.midX) <= reach {
                    guard !others.contains(where: { abs($0.midX - x) < ($0.width + body.width) / 2 && abs($0.minY - ledge.y) < body.height }) else { continue }
                    spots.append((ledge, x))
                    break
                }
            }
            guard let (ledge, x) = spots.first else { return started(false) }
            started(true)
            self.jump(onto: ledge, at: x)
        }
    }

    private func jump(onto ledge: Ledge, at middle: CGFloat) {
        perch = ledge
        let from = pet.window.frame.origin
        let to = CGPoint(x: from.x + middle - pet.bodyFrame.midX, y: pet.originY(standingAt: ledge.y))
        start(Leap(from: from, to: to, isFall: false, duration: 0.45 + Double(abs(to.y - from.y)) / 1300, start: nil) { [weak self] in
            self?.pet.landed(falling: false)
        })
    }

    /// Over someone standing in its way, in the middle of a walk that goes on afterwards.
    func jumpOver(to left: CGFloat, y: CGFloat? = nil, height: CGFloat) {
        guard !isInTheAir else { return }
        let from = pet.window.frame.origin
        leap = Leap(from: from, to: CGPoint(x: left, y: y ?? from.y), isFall: false, duration: 0.55, clears: height, start: nil) { [weak self] in
            self?.pet.scene.playWobble(intensity: 0.8)
        }
        pet.requestActiveFrameRate(for: 1.4)
    }

    private func start(_ leap: Leap) {
        self.leap = leap
        pet.beginLeap(for: leap.duration + 0.8)
    }

    /// Down again of its own accord, to where it lives.
    func getDown() {
        guard perch != nil, leap == nil else { return }
        perch = nil
        let from = pet.window.frame.origin, home = pet.home
        start(Leap(from: from, to: home, isFall: false, duration: 0.45 + Double(abs(home.y - from.y)) / 1500, start: nil) { [weak self] in
            self?.pet.landed(falling: false)
        })
    }

    /// Nothing under it any more.
    func fall() {
        guard perch != nil else { return }
        perch = nil
        let from = pet.window.frame.origin, ground = pet.home.y
        guard from.y - ground > 2 else { return leap = nil }
        onFall?()
        start(Leap(from: from, to: CGPoint(x: from.x, y: ground), isFall: true,
                   duration: max(Double((2 * (from.y - ground) / Self.gravity).squareRoot()), 0.12), start: nil) { [weak self] in
            self?.pet.landed(falling: true)
        })
    }

    /// Set down by hand: takes hold if that was on a window's edge. Tells whether it did.
    func grab(then grabbed: @escaping (Bool) -> Void) {
        lookout.look { [weak self] windows in
            guard let self, self.perch == nil, !self.isInTheAir, self.pet.canLeap, let visible = self.pet.visibleFrame else { return grabbed(false) }
            let body = self.pet.bodyFrame
            let ledge = Ledge.all(among: windows, in: visible, for: body.size)
                .filter { $0.range.contains(body.midX) && abs($0.y - body.minY) <= Self.grabs }
                .min { abs($0.y - body.minY) < abs($1.y - body.minY) }
            guard let ledge else { return grabbed(false) }
            self.perch = ledge
            grabbed(true)
            self.pet.shift(by: CGVector(dx: 0, dy: ledge.y - body.minY))
        }
    }

    /// Picked up, or put somewhere else: it lets go, and that is all.
    func letGo() {
        perch = nil
        drop = nil
        leap = nil
    }

    /// How far its window's left edge may go while it sits up there.
    var range: (CGFloat, CGFloat)? {
        guard let perch else { return nil }
        let body = pet.bodyFrame, left = pet.window.frame.minX
        let low = left + perch.range.lowerBound - body.minX
        return (low, max(left + perch.range.upperBound - body.maxX, low))
    }
}
