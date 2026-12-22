import CoreGraphics
import Foundation

/// Counts how hard something held is being shaken: the turns of its movement, back and forth,
/// that come quickly one on another while it is moving fast.
struct ShakeCounter {
    /// Faster than this, in points per second, a turn counts.
    static let speed: CGFloat = 350
    /// Turns further apart than this, in seconds, start a new count.
    static let gap: TimeInterval = 0.7

    /// The most turns in a row so far.
    private(set) var mostTurns = 0
    private var horizontal = Axis()
    private var vertical = Axis()

    private struct Axis {
        var sign: CGFloat = 0
        var turns = 0
        var lastTurnAt: TimeInterval = -.infinity

        /// Takes in the speed along this axis; returns the turns in a row so far.
        mutating func add(_ speed: CGFloat, at time: TimeInterval) -> Int {
            guard abs(speed) >= ShakeCounter.speed else { return turns }
            let now: CGFloat = speed > 0 ? 1 : -1
            if sign != 0, now != sign {
                turns = time - lastTurnAt <= ShakeCounter.gap ? turns + 1 : 1
                lastTurnAt = time
            }
            sign = now
            return turns
        }
    }

    /// Takes in how fast it is moving now, in points per second.
    mutating func add(_ velocity: CGVector, at time: TimeInterval) {
        let turns = max(horizontal.add(velocity.dx, at: time), vertical.add(velocity.dy, at: time))
        mostTurns = max(mostTurns, turns)
    }
}

/// Tells a hand stroking something from a pointer passing over it: the pointer going one way and
/// coming back, far enough each time, and again soon after.
struct StrokeDetector {
    /// Turns closer together than this, in seconds, belong to one stroking.
    static let span: TimeInterval = 2.0

    /// The furthest point of the present stroke so far.
    private var extreme: CGFloat?
    /// Which way the present stroke goes: 1 to the right, -1 to the left, 0 not yet known.
    private var direction: CGFloat = 0
    private var turns: [TimeInterval] = []

    /// How many times it has turned back lately.
    var recentTurns: Int { turns.count }

    mutating func reset() {
        extreme = nil
        direction = 0
        turns.removeAll()
    }

    /// Takes in where the pointer is across, and returns whether it has just turned back after a
    /// stroke at least `travel` long.
    mutating func add(x: CGFloat, at time: TimeInterval, travel: CGFloat) -> Bool {
        turns.removeAll { time - $0 > Self.span }
        guard let far = extreme else {
            extreme = x
            return false
        }
        if direction == 0 {
            if abs(x - far) >= travel {
                direction = x > far ? 1 : -1
                extreme = x
            }
            return false
        }
        if (x - far) * direction > 0 {
            // Still on its way.
            extreme = x
            return false
        }
        guard (far - x) * direction >= travel else { return false }
        direction = -direction
        extreme = x
        turns.append(time)
        return true
    }
}
