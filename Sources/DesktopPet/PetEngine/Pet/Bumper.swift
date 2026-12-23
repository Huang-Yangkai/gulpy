import AppKit

/// Has the slimes be in each other's way: one walking into another is stopped by it, one thrown at
/// another knocks it along, and two standing in the same place make room for each other.
@MainActor
final class Bumper {
    unowned let pet: PetWindowController
    /// Everyone on the desktop, this one too.
    var everyone: () -> [PetWindowController] = { [] }
    /// On its way to someone with no room to get past those in between: it goes through them.
    var passes = false

    private var lastBump: TimeInterval = 0
    private var lastCheck: TimeInterval = 0
    private var stepsAside = 0

    /// Bodies touch when their middles are this much of their widths apart: they are round, so the
    /// boxes around them overlap a little first.
    static let touching: CGFloat = 0.97
    /// Faster than this, in body heights per second, it does not nudge the other but knocks it away.
    static let knocksFrom: Double = 2.5
    /// How much of its speed goes over to another one of its own size.
    static let passedOn: Double = 0.65
    /// After this many steps aside without getting clear there is no room, and it lets it be.
    static let mostStepsAside = 12

    init(pet: PetWindowController) { self.pet = pet }

    // MARK: - Who is in the way

    /// How far apart the middles of the two are when they touch.
    private func reach(to other: PetWindowController) -> CGFloat {
        (pet.bodyFrame.width + other.bodyFrame.width) / 2 * Self.touching
    }

    /// The others it can run into where it is now.
    private func solid() -> [PetWindowController] {
        guard pet.preferences.collides, pet.scene.usesSlime, !passes, !pet.scene.isCarried, !pet.climber.isInTheAir else { return [] }
        let body = pet.bodyFrame, feet = body.minY + pet.scene.heightOffGround
        return everyone().filter { other in
            guard other !== pet, other.isOut, other.scene.usesSlime, !other.scene.isCarried, !other.climber.isInTheAir else { return false }
            // Those on a visit are there to be close to each other.
            if let meeting = pet.meeting, meeting === other.meeting { return false }
            let box = other.bodyFrame
            return abs(box.minY + other.scene.heightOffGround - feet) < min(body.height, box.height) * 0.45
        }
    }

    /// The closest one that way, and how much room there is before they touch: below 0 if they
    /// already overlap.
    private func next(towards way: CGFloat, from middle: CGFloat) -> (pet: PetWindowController, room: CGFloat)? {
        solid().map { ($0, ($0.bodyFrame.midX - middle) * way) }
            .filter { $0.1 > 0 }
            .map { (pet: $0.0, room: $0.1 - reach(to: $0.0)) }
            .min { $0.room < $1.room }
    }

    // MARK: - Running into one

    /// It is about to move itself from `x` to `next` (its window's left edge): how far it gets.
    /// Whoever stops it feels it.
    func stop(from x: CGFloat, to next: CGFloat) -> CGFloat {
        guard next != x else { return next }
        let way: CGFloat = next > x ? 1 : -1
        let middle = pet.bodyFrame.midX - pet.window.frame.minX + x
        guard let (other, room) = self.next(towards: way, from: middle), room < abs(next - x) else { return next }
        bump(into: other, way)
        return x + way * max(room, 0)
    }

    private func bump(into other: PetWindowController, _ way: CGFloat) {
        let now = CACurrentMediaTime(), speed = pet.scene.speedAlong * Double(way)
        guard speed > 0.4, now - lastBump > 0.3 else { return }
        lastBump = now
        guard speed > Self.knocksFrom else { return other.scene.push(towards: way) }
        // The bigger one sends the smaller one further than the other way round.
        let own = pet.bodyFrame, box = other.bodyFrame
        let weight = Double(own.width * own.height), against = Double(box.width * box.height)
        let given = speed * Double(own.height / box.height) * Self.passedOn * 2 * weight / (weight + against)
        other.knocked(by: given * Double(way))
    }

    // MARK: - Getting past

    enum Way { case clear, over(CGFloat), blocked }

    /// Walking to where its window's left edge is at `goal`, with hops of `length`: whether someone
    /// is in the way, and where it would come down if it jumped over them.
    func way(to goal: CGFloat, hop length: CGFloat) -> Way {
        let body = pet.bodyFrame, left = pet.window.frame.minX
        let side: CGFloat = goal > left ? 1 : -1
        guard let (other, room) = next(towards: side, from: body.midX), room < length * 0.4, room < abs(goal - left) else { return .clear }
        guard let (low, high) = pet.groundRange else { return .blocked }
        // Right behind it, or behind the next one if that place is taken too.
        var middle = other.bodyFrame.midX + side * reach(to: other) * 1.05
        let bodies = everyone().filter { $0 !== pet && $0.isOut }.map { $0.climber.landing ?? $0.bodyFrame }
            .filter { abs($0.minY - body.minY) < body.height }
            .sorted { $0.midX * side < $1.midX * side }
        for box in bodies where abs(box.midX - middle) < (box.width + body.width) / 2 * Self.touching {
            middle = box.midX + side * (box.width + body.width) / 2 * 1.02
        }
        let edge = left + middle - body.midX
        // No further than it meant to go.
        guard edge >= low, edge <= high, (goal - edge) * side > -length * 0.5 else { return .blocked }
        return .over(edge)
    }

    /// How high it has to go to clear whoever stands between here and there.
    func height(to edge: CGFloat) -> CGFloat {
        let from = pet.bodyFrame, to = from.offsetBy(dx: edge - pet.window.frame.minX, dy: 0)
        let between = everyone().filter { $0 !== pet && $0.isOut && abs($0.bodyFrame.minY - from.minY) < from.height }
            .map(\.bodyFrame).filter { $0.midX > min(from.midX, to.midX) && $0.midX < max(from.midX, to.midX) }
        return max(between.map(\.height).max() ?? 0, from.height * 0.7) * 1.15
    }

    // MARK: - Standing in the same place

    /// Now and then, while nothing is going on: moves a little aside if it stands in another one.
    func update(at time: TimeInterval) {
        guard time - lastCheck > 0.5 else { return }
        lastCheck = time
        guard pet.preferences.collides, pet.mayStepAside else { return }
        let body = pet.bodyFrame
        let closest = solid().map { ($0, reach(to: $0) - abs($0.bodyFrame.midX - body.midX)) }.max { $0.1 < $1.1 }
        guard let (other, overlap) = closest, overlap > max(body.width * 0.04, 1.5) else {
            stepsAside = 0
            return
        }
        guard stepsAside < Self.mostStepsAside, let (low, high) = pet.groundRange else { return }
        let apart = body.midX - other.bodyFrame.midX
        let side: CGFloat = apart != 0 ? (apart > 0 ? 1 : -1) : (ObjectIdentifier(pet) > ObjectIdentifier(other) ? 1 : -1)
        stepsAside += 1
        // Both go, each half of the way, unless one has the edge of the screen behind it.
        let left = pet.window.frame.minX
        let length = min(max(overlap / 2, 2) + 1, body.height * 0.25, side > 0 ? high - left : left - low)
        guard length > 0.5 else { return }
        pet.scene.hop(by: side * length, height: 0.06)
    }
}
