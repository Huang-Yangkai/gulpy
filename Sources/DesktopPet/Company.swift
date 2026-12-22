import AppKit

/// What the slimes get up to with each other: one hops over to another, they do something together,
/// and it goes back home. Only one visit is on at a time.
@MainActor
final class Company {
    enum Encounter: CaseIterable, Equatable {
        /// They hop for joy at seeing each other.
        case greet
        /// They shove each other about a little.
        case tussle
        /// They fall asleep side by side.
        case nap
        /// The other has just eaten, and it would like some too.
        case beg
    }
    enum Line { case hello, tussle, beg, refuse }

    /// Everyone on the desktop.
    var pets: () -> [PetWindowController] = { [] }
    /// What is said at such a moment, or nothing.
    var line: (Line) -> String? = { _ in nil }
    var now: () -> Date = { Date() }
    /// Between 0 and 1; tests bring their own.
    var chance: () -> Double = { Double.random(in: 0..<1) }

    private(set) var meeting: Meeting?
    private(set) var quietUntil = Date.distantPast
    private var begging: DispatchWorkItem?

    /// How far one goes to see another, as a multiple of how far it strolls.
    static let reach: CGFloat = 4

    // MARK: - Who is where

    /// The one a file at this place of the screen is meant for: the closest. Their windows are
    /// larger than they are, so where two stand together their windows both hold the place.
    func nearest(to point: CGPoint) -> PetWindowController? {
        pets().filter(\.isOut).min { $0.foodDistance(to: point) < $1.foodDistance(to: point) }
    }

    /// Where `guest`'s window has its left edge when it stands right beside `host`; `nil` if it
    /// cannot get there.
    func spot(for guest: PetWindowController, beside host: PetWindowController) -> CGFloat? {
        let one = guest.bodyFrame, other = host.bodyFrame
        // They stay on the ground they are on, so that has to be the same.
        guard abs(one.minY - other.minY) < min(one.height, other.height) * 0.3,
              guest.window.screen === host.window.screen, let (low, high) = guest.groundRange else { return nil }
        let apart = (one.width + other.width) / 2
        let side: CGFloat = one.midX < other.midX ? -1 : 1
        for side in [side, -side] {
            let middle = other.midX + side * apart
            let edge = guest.window.frame.minX + middle - one.midX
            guard edge >= low, edge <= high else { continue }
            let taken = pets().contains { third in
                guard third !== guest, third !== host, third.isOut else { return false }
                let body = third.bodyFrame
                return abs(body.midX - middle) < (body.width + one.width) / 2 * 0.9 && abs(body.minY - one.minY) < one.height
            }
            if !taken { return edge }
        }
        return nil
    }

    // MARK: - Visits

    /// One is looking for something to do: whether it goes to see another.
    func seek(_ guest: PetWindowController) -> Bool {
        guard meeting == nil, now() >= quietUntil, guest.isFree, guest.restingState == .idle, chance() < 0.5 else { return false }
        let far = CGFloat(guest.preferences.roamRadius) * Self.reach
        let hosts = pets().filter { $0 !== guest && $0.isFree && $0.restingState == .idle && abs($0.bodyFrame.midX - guest.bodyFrame.midX) < far }
        guard let host = hosts.min(by: { abs($0.bodyFrame.midX - guest.bodyFrame.midX) < abs($1.bodyFrame.midX - guest.bodyFrame.midX) }) else { return false }
        // The later it is, the sleepier they are.
        let naps = DayRhythm.part(of: now()) == .day ? 0.25 : 0.6, dice = chance()
        return visit(guest, host, for: dice < naps ? .nap : dice < naps + (1 - naps) * 0.55 ? .greet : .tussle)
    }

    @discardableResult
    func visit(_ guest: PetWindowController, _ host: PetWindowController, for encounter: Encounter) -> Bool {
        guard meeting == nil, guest !== host, guest.isFree, host.isFree, let spot = spot(for: guest, beside: host) else { return false }
        let meeting = Meeting(guest: guest, host: host, encounter: encounter, line: line) { [weak self] in
            guard let self else { return }
            self.meeting = nil
            self.quietUntil = self.now().addingTimeInterval(.random(in: 60...150) / guest.preferences.activity)
        }
        self.meeting = meeting
        meeting.begin(at: spot)
        return true
    }

    /// One has been fed something. When it has gone down, whoever is closest may come and beg. Not
    /// before: nobody is to get in the way of a file meant for another.
    func fed(_ eater: PetWindowController) {
        begging?.cancel()
        guard chance() < 0.6 else { return }
        let work = DispatchWorkItem { [weak self, weak eater] in
            guard let self, let eater, eater.isFree else { return }
            let far = CGFloat(eater.preferences.roamRadius) * Self.reach
            let others = self.pets()
                .filter { $0 !== eater && $0.isFree && abs($0.bodyFrame.midX - eater.bodyFrame.midX) < far }
                .sorted { abs($0.bodyFrame.midX - eater.bodyFrame.midX) < abs($1.bodyFrame.midX - eater.bodyFrame.midX) }
            for other in others where self.visit(other, eater, for: .beg) { return }
        }
        begging = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }
}

/// One visit, from setting out to parting. It is over early if anything else comes up for either.
@MainActor
final class Meeting {
    let guest: PetWindowController, host: PetWindowController
    let encounter: Company.Encounter
    private let line: (Company.Line) -> String?
    private let done: () -> Void
    private var steps: [DispatchWorkItem] = []
    private(set) var isOver = false
    private(set) var hasMet = false

    init(guest: PetWindowController, host: PetWindowController, encounter: Company.Encounter,
         line: @escaping (Company.Line) -> String?, done: @escaping () -> Void) {
        self.guest = guest
        self.host = host
        self.encounter = encounter
        self.line = line
        self.done = done
    }

    /// The way from the guest to the host.
    private var way: CGFloat { guest.bodyFrame.midX < host.bodyFrame.midX ? 1 : -1 }

    func begin(at spot: CGFloat) {
        guest.join(self)
        host.join(self)
        host.scene.look(towards: -way)
        // One that cannot get there is not waited for forever.
        after(60) { $0.end() }
        guest.walk(to: spot) { [weak self] in self?.meet() }
    }

    private func after(_ delay: TimeInterval, _ step: @escaping @MainActor (Meeting) -> Void) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isOver else { return }
            step(self)
        }
        steps.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Both take on a look, facing each other.
    private func face(_ guestLook: PetVisualState? = nil, _ hostLook: PetVisualState? = nil) {
        guest.scene.setState(guestLook ?? guest.restingState)
        host.scene.setState(hostLook ?? host.restingState)
        guest.scene.look(towards: way)
        host.scene.look(towards: -way)
    }

    private func meet() {
        guard !isOver else { return }
        hasMet = true
        face()
        let pink = NSColor(hex: "#FF8FB1")!
        switch encounter {
        case .greet:
            after(0.4) {
                $0.face(.happy, .happy)
                $0.host.scene.emit("heart.fill", color: pink, count: 4)
                if let words = $0.line(.hello) { $0.guest.say(words) }
            }
            after(2.2) { $0.face() }
            after(4.4) { $0.end() }
        case .tussle:
            for round in 0..<3 {
                let start = 0.5 + Double(round) * 1.7
                after(start) { $0.shove(from: $0.guest, to: $0.host, $0.way) }
                after(start + 0.85) { $0.shove(from: $0.host, to: $0.guest, -$0.way) }
            }
            after(1.5) { if let words = $0.line(.tussle) { $0.host.say(words) } }
            after(6) {
                $0.face(.happy, .annoyed)
            }
            after(7.4) { $0.end() }
        case .nap:
            after(0.6) { $0.face(.yawning) }
            after(2.2) { $0.face(.sleepy, .yawning) }
            after(3.8) { $0.face(.sleepy, .sleepy) }
            after(26) {
                $0.face()
                $0.host.scene.stretch()
            }
            after(27.5) { $0.guest.scene.stretch() }
            after(30.5) { $0.end() }
        case .beg:
            after(0.3) { if let words = $0.line(.beg) { $0.guest.say(words) } }
            after(0.5) { _ = $0.guest.scene.hop(by: 0, height: 0.09) }
            after(1.3) { _ = $0.guest.scene.hop(by: 0, height: 0.09) }
            after(2.6) {
                // Looks the other way.
                $0.host.scene.look(towards: $0.way)
                $0.host.scene.playWobble(intensity: 0.6)
                if let words = $0.line(.refuse) { $0.host.say(words) }
            }
            after(3.6) { $0.guest.scene.setState(.bored) }
            after(6.2) { $0.end() }
        }
    }

    /// A little hop against the other, which gives under it.
    private func shove(from one: PetWindowController, to other: PetWindowController, _ way: CGFloat) {
        one.scene.hop(by: 0, height: 0.08)
        one.scene.look(towards: way)
        after(0.22) { _ in other.scene.push(towards: way) }
    }

    /// Something else has come up for one of them: a hand, a file, a meal.
    func broken(by one: PetWindowController) {
        guard !isOver else { return }
        finish()
        let other = one === guest ? host : guest
        other.leave(goingHome: other === guest)
    }

    /// Poked in its sleep, both wake up.
    func poked() { if encounter == .nap, hasMet { end() } }

    private func end() {
        guard !isOver else { return }
        finish()
        host.leave(goingHome: false)
        guest.leave(goingHome: true)
    }

    private func finish() {
        isOver = true
        steps.forEach { $0.cancel() }
        steps = []
        done()
    }
}
