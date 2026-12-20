import CoreGraphics
import Foundation
import SpriteKit

private func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
private func * (v: CGPoint, scale: CGFloat) -> CGPoint { CGPoint(x: v.x * scale, y: v.y * scale) }

/// A soft body for the pet: a small grid of points joined by springs, each of which also remembers
/// its place in the resting shape.
///
/// Whatever holds the pet moves with the window: its feet when it stands, the pointer when it is
/// carried. Everything else has inertia: it is left behind when the hand speeds up, overshoots
/// when the hand stops, and swings back and forth until the springs have calmed it down. That is
/// what makes it wobble when the mouse is shaken, and leave it alone on an even, straight drag.
///
/// The springs are real ones: each pulls along the line between its two points. So when the body
/// is squashed, the diagonal springs are compressed and push the sides outwards: it bulges.
///
/// Distances are in units of the sprite's own size, so it behaves the same at every pet size.
struct JellyField {
    struct Point {
        let rest: CGPoint
        var offset: CGPoint = .zero
        var velocity: CGPoint = .zero
        var isPinned = false
    }

    // Tuning, in radians per second: a soft fruit gum.
    /// A gentle pull of every point back to where it belongs, which guarantees that the body always
    /// ends up in its own shape. The springs below do most of the work; this is the safety net.
    var shapeFrequency: CGFloat = 11
    /// How long it keeps swinging. Low, so that it jiggles a few times before settling, but not
    /// so low that it is still trembling seconds later.
    var shapeDamping: CGFloat = 0.16
    /// How stiff the springs are: how fast a shake travels through the body, and how springy it is.
    var springFrequency: CGFloat = 40
    var springDamping: CGFloat = 0.45

    /// How far a point may leave its place, as a fraction of the sprite's size.
    static let offsetLimit: CGFloat = 0.3
    /// How much further apart than usual two neighbouring points may be pushed. Past a certain
    /// point the grid would fold over on itself, and the drawing would show a notch.
    static let strutSlack: CGFloat = 0.35
    /// How far the points on the very edge of the grid may move. The drawing does not fill its
    /// square: there is a margin around the pet, narrowest at its sides. If the edge of the grid
    /// were pulled into that margin, it would cut into the pet, so it is kept well outside it.
    static let edgeSlack: CGFloat = 0.07
    /// Speeds are capped to this, in sizes per second, so that nothing can blow up.
    static let velocityLimit: CGFloat = 12
    /// The simulation always runs in steps this short, whatever the frame rate.
    static let step: TimeInterval = 1.0 / 400

    let columns: Int
    let rows: Int
    private(set) var points: [Point]
    /// One spring: the point at the other end, how much it counts (a point's springs add up to 1),
    /// and the direction from this point to that one.
    private struct Spring {
        let point: Int
        let weight: CGFloat
        let dirX: CGFloat
        let dirY: CGFloat
    }
    private let springs: [[Spring]]
    /// For each point, the neighbours it sits next to in the grid's rows and columns.
    private let struts: [[(point: Int, limit: CGFloat)]]

    init(columns: Int = 8, rows: Int = 8) {
        self.columns = max(columns, 1)
        self.rows = max(rows, 1)
        var points: [Point] = []
        for row in 0...self.rows {
            for column in 0...self.columns {
                points.append(Point(
                    rest: CGPoint(x: CGFloat(column) / CGFloat(self.columns), y: CGFloat(row) / CGFloat(self.rows)),
                    isPinned: row == 0
                ))
            }
        }
        self.points = points

        var springs: [[Spring]] = []
        // Side by side and stacked weigh most, then diagonals, then points two places away, which
        // keep the body from folding like cloth.
        let reach: [(dc: Int, dr: Int, weight: CGFloat)] = [
            (1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1),
            (1, 1, 0.6), (1, -1, 0.6), (-1, 1, 0.6), (-1, -1, 0.6),
            (2, 0, 0.4), (-2, 0, 0.4), (0, 2, 0.4), (0, -2, 0.4),
        ]
        for row in 0...self.rows {
            for column in 0...self.columns {
                var own: [(point: Int, weight: CGFloat, dx: CGFloat, dy: CGFloat)] = []
                for (dc, dr, weight) in reach {
                    let c = column + dc, r = row + dr
                    if (0...self.columns).contains(c), (0...self.rows).contains(r) {
                        own.append((r * (self.columns + 1) + c, weight, CGFloat(dc) / CGFloat(self.columns), CGFloat(dr) / CGFloat(self.rows)))
                    }
                }
                let total = own.reduce(0) { $0 + $1.weight }
                springs.append(own.map { point, weight, dx, dy in
                    let length = max(hypot(dx, dy), 0.0001)
                    return Spring(point: point, weight: weight / total, dirX: dx / length, dirY: dy / length)
                })
            }
        }
        self.springs = springs

        // Neighbours side by side and stacked, with how far apart they are allowed to get.
        var struts: [[(point: Int, limit: CGFloat)]] = []
        for row in 0...self.rows {
            for column in 0...self.columns {
                var own: [(point: Int, limit: CGFloat)] = []
                for (dc, dr) in [(1, 0), (0, 1)] {
                    let c = column + dc, r = row + dr
                    if (0...self.columns).contains(c), (0...self.rows).contains(r) {
                        let spacing = hypot(CGFloat(dc) / CGFloat(self.columns), CGFloat(dr) / CGFloat(self.rows))
                        own.append((r * (self.columns + 1) + c, spacing * Self.strutSlack))
                    }
                }
                struts.append(own)
            }
        }
        self.struts = struts
    }

    // MARK: - State

    /// Whether anything is still visibly moving or out of place. The limits are far below what
    /// can be seen (a twentieth of a percent of the body's size), but loose enough for a body to
    /// count as at rest once the last corner has stopped trembling.
    var isActive: Bool {
        points.contains { abs($0.offset.x) > 0.0005 || abs($0.offset.y) > 0.0005
            || abs($0.velocity.x) > 0.004 || abs($0.velocity.y) > 0.004 }
    }

    /// The largest distance any point has from its place, as a fraction of the sprite's size.
    var largestOffset: CGFloat {
        points.map { max(abs($0.offset.x), abs($0.offset.y)) }.max() ?? 0
    }

    // MARK: - What holds it

    /// How long the bottom row takes to settle onto the ground when the pet is set down.
    private static let settleTime: TimeInterval = 0.3
    /// How much of that is left; zero when the bottom row simply is held.
    private var settling: TimeInterval = 0

    /// Put down: from now on the bottom row is drawn to its place and held there, the way feet
    /// take hold of the ground. It is eased there rather than fixed in an instant, so that a body
    /// which is still swinging when it is let go carries on swinging instead of being yanked.
    mutating func settleOntoTheGround() {
        settling = Self.settleTime
        for index in points.indices { points[index].isPinned = false }
    }

    /// Standing on the ground again: the bottom row stays put, everything else is free.
    mutating func stand() {
        settling = 0
        for index in points.indices {
            let bottom = index / (columns + 1) == 0
            points[index].isPinned = bottom
            if bottom { points[index].offset = .zero; points[index].velocity = .zero }
        }
    }

    /// Held by the pointer at one point, given in the sprite's own unit coordinates (0…1 from the
    /// bottom-left corner). Only the nearest grid point is held; the rest of the body hangs from it.
    mutating func hold(at unit: CGPoint) {
        settling = 0
        let wanted = CGPoint(x: min(max(unit.x, 0), 1), y: min(max(unit.y, 0), 1))
        var nearest = 0
        var best = CGFloat.greatestFiniteMagnitude
        for (index, point) in points.enumerated() {
            let distance = hypot(point.rest.x - wanted.x, point.rest.y - wanted.y)
            if distance < best { best = distance; nearest = index }
        }
        for index in points.indices {
            points[index].isPinned = index == nearest
            if index == nearest { points[index].offset = .zero; points[index].velocity = .zero }
        }
    }

    // MARK: - What moves it

    /// How long the measured window speed is averaged over. Mouse positions arrive unevenly, so
    /// that on an even drag one frame shows twice the step and the next none; averaging keeps such
    /// alternation from looking like acceleration. It is a span of time, not a number of frames,
    /// so that the feel is the same at every frame rate.
    private static let speedAveragingTime: Double = 1.0 / 45
    /// How fast the window was moving at the end of the last frame, in points per second.
    private var lastWindowSpeed: CGVector?

    /// A jolt downwards through everything that is not held (a landing, being set down, a fidget):
    /// the body squashes, bulges out and swings back.
    mutating func bump(downwards speed: CGFloat) {
        for index in points.indices where !points[index].isPinned {
            points[index].velocity.y -= speed
        }
    }

    /// A finger poked into it at `unit`: the points around it are pushed down and away.
    mutating func poke(at unit: CGPoint, strength: CGFloat) {
        for index in points.indices where !points[index].isPinned {
            let apart = CGPoint(x: points[index].rest.x - unit.x, y: points[index].rest.y - unit.y)
            let falloff = exp(-(apart.x * apart.x + apart.y * apart.y) / 0.07)
            points[index].velocity.y -= strength * falloff * 0.7
            points[index].velocity.x += strength * falloff * (apart.x >= 0 ? 1 : -1) * 0.25
        }
    }

    mutating func calmDown() {
        for index in points.indices {
            points[index].offset = .zero
            points[index].velocity = .zero
        }
    }

    /// Forgets what the window was doing, so that the next frame sets a new starting point.
    mutating func forgetWindowMotion() {
        lastWindowSpeed = nil
    }

    // MARK: - Simulation

    /// Advances the simulation by `duration` seconds, in fixed short steps.
    ///
    /// `windowVelocity` is how fast the window moved during that time, in points per second (nil
    /// when it is not known). What the body feels is the change in that speed from one frame to
    /// the next: inertia pushes everything that is not held against the acceleration.
    mutating func advance(by duration: TimeInterval, windowVelocity: CGVector?, bodySize: CGSize) {
        let whole = min(max(duration, 0), 0.1)
        guard whole > 0 else { return }

        var push = CGPoint.zero
        if let windowVelocity, bodySize.width > 0, bodySize.height > 0 {
            let share = CGFloat(1 - exp(-whole / Self.speedAveragingTime))
            let speed = lastWindowSpeed.map { previous in
                CGVector(dx: previous.dx + (windowVelocity.dx - previous.dx) * share,
                         dy: previous.dy + (windowVelocity.dy - previous.dy) * share)
            }
            // The first frame only sets the starting point: nothing can be said about acceleration yet.
            if let speed, let previous = lastWindowSpeed {
                push = CGPoint(
                    x: -(speed.dx - previous.dx) / CGFloat(whole) / bodySize.width,
                    y: -(speed.dy - previous.dy) / CGFloat(whole) / bodySize.height
                )
            }
            lastWindowSpeed = speed ?? windowVelocity
        } else {
            lastWindowSpeed = nil
        }

        // A body lying still with nothing pushing it stays that way: no need to work it out,
        // unless its feet are still on their way to the ground.
        guard push != .zero || isActive || settling > 0 else { return }

        var remaining = whole
        while remaining > 0 {
            let dt = min(Self.step, remaining)
            remaining -= dt
            step(by: CGFloat(dt), push: push)
        }
        if settling > 0 {
            settling -= whole
            if settling <= 0 { stand() }
        }
    }

    private mutating func step(by dt: CGFloat, push: CGPoint) {
        let shape = shapeFrequency * shapeFrequency
        let shapeDrag = 2 * shapeDamping * shapeFrequency
        let stiffness = springFrequency * springFrequency
        let springDrag = 2 * springDamping * springFrequency

        var accelerations = [CGPoint](repeating: .zero, count: points.count)
        for index in points.indices where !points[index].isPinned {
            let point = points[index]
            var force = CGPoint(
                x: -point.offset.x * shape - point.velocity.x * shapeDrag + push.x,
                y: -point.offset.y * shape - point.velocity.y * shapeDrag + push.y
            )
            // While it is being set down, the bottom row is pulled to its place just strongly
            // enough to arrive without overshooting.
            if settling > 0 && index / (columns + 1) == 0 {
                let grip = 2 * .pi * 4.5 / Self.settleTime
                force.x -= point.offset.x * grip * grip + point.velocity.x * 2 * grip
                force.y -= point.offset.y * grip * grip + point.velocity.y * 2 * grip
            }
            for spring in springs[index] {
                let other = points[spring.point]
                // How far the other end has moved along the spring, and how fast. Only that part
                // counts: a spring does not care about movement sideways to it.
                let stretch = (other.offset.x - point.offset.x) * spring.dirX + (other.offset.y - point.offset.y) * spring.dirY
                let stretching = (other.velocity.x - point.velocity.x) * spring.dirX + (other.velocity.y - point.velocity.y) * spring.dirY
                // The damper pushes along the spring the way the other end is moving, so that it
                // narrows the difference in speed instead of widening it.
                let pull = spring.weight * (stretch * stiffness + stretching * springDrag)
                force.x += pull * spring.dirX
                force.y += pull * spring.dirY
            }
            accelerations[index] = force
        }
        // Velocities first, then positions with the new velocities: this stays stable where plain
        // Euler would not.
        for index in points.indices where !points[index].isPinned {
            let velocity = points[index].velocity + accelerations[index] * dt
            points[index].velocity = CGPoint(
                x: Self.clamp(velocity.x, to: Self.velocityLimit),
                y: Self.clamp(velocity.y, to: Self.velocityLimit)
            )
        }
        for index in points.indices where !points[index].isPinned {
            let offset = points[index].offset + points[index].velocity * dt
            points[index].offset = CGPoint(
                x: Self.clamp(offset.x, to: Self.offsetLimit),
                y: Self.clamp(offset.y, to: Self.offsetLimit)
            )
        }
        limitStrain()
        keepEdgeOut()
        limitStrain()
        keepEdgeOut()
    }

    /// Keeps the outermost points of the grid close to where they are, so that the edge of the
    /// drawing stays in the empty margin around the pet.
    private mutating func keepEdgeOut() {
        for row in 0...rows {
            for column in 0...columns {
                guard row == 0 || row == rows || column == 0 || column == columns else { continue }
                let index = row * (columns + 1) + column
                guard !points[index].isPinned else { continue }
                points[index].offset = CGPoint(
                    x: Self.clamp(points[index].offset.x, to: Self.edgeSlack),
                    y: Self.clamp(points[index].offset.y, to: Self.edgeSlack)
                )
            }
        }
    }

    /// Pulls neighbouring points back towards each other when a violent shake has stretched the
    /// grid further than it can go without folding.
    private mutating func limitStrain() {
        for index in points.indices where !points[index].isPinned {
            for strut in struts[index] {
                let other = points[strut.point]
                let apart = CGPoint(x: points[index].offset.x - other.offset.x, y: points[index].offset.y - other.offset.y)
                let distance = hypot(apart.x, apart.y)
                guard distance > strut.limit, distance > 0 else { continue }
                // When both are free each gives way by half; a held point does not move at all.
                let yield = other.isPinned ? (distance - strut.limit) / distance : (distance - strut.limit) / distance / 2
                points[index].offset = CGPoint(x: points[index].offset.x - apart.x * yield, y: points[index].offset.y - apart.y * yield)
                if !other.isPinned {
                    points[strut.point].offset = CGPoint(x: other.offset.x + apart.x * yield, y: other.offset.y + apart.y * yield)
                }
            }
        }
    }

    // MARK: - Drawing

    /// The deformed grid, for `SKSpriteNode.warpGeometry`.
    func warpGeometry() -> SKWarpGeometryGrid {
        var source: [vector_float2] = []
        var destination: [vector_float2] = []
        source.reserveCapacity(points.count)
        destination.reserveCapacity(points.count)
        for point in points {
            source.append(vector_float2(Float(point.rest.x), Float(point.rest.y)))
            destination.append(vector_float2(Float(point.rest.x + point.offset.x), Float(point.rest.y + point.offset.y)))
        }
        return SKWarpGeometryGrid(__columns: columns, rows: rows, sourcePositions: source, destPositions: destination)
    }

    private static func clamp(_ value: CGFloat, to limit: CGFloat) -> CGFloat {
        min(max(value, -limit), limit)
    }
}
