import CoreGraphics
import Foundation
import SpriteKit
import simd

/// What the scene asks of a soft body, whichever one it is (`JellyField` or `SlimeBody`).
protocol SoftBody {
    /// The warp grid it draws with, over the whole frame.
    var columns: Int { get }
    var rows: Int { get }
    var isActive: Bool { get }
    /// The largest distance any point of the drawing is from its place, as a share of the frame.
    var largestOffset: CGFloat { get }
    mutating func calmDown()
    /// `unit` is a point of the frame, 0…1 from its bottom-left corner.
    mutating func poke(at unit: CGPoint, strength: CGFloat)
    mutating func bump(downwards speed: CGFloat)
    mutating func hold(at unit: CGPoint)
    mutating func settleOntoTheGround()
    mutating func advance(by duration: TimeInterval, windowVelocity: CGVector?, bodySize: CGSize)
    func warpGeometry() -> SKWarpGeometryGrid
    /// Does something to the body if it is a `SlimeBody`, in place; nothing otherwise.
    mutating func withSlime<Result>(_ change: (inout SlimeBody) -> Result) -> Result?
}

extension SoftBody {
    mutating func withSlime<Result>(_ change: (inout SlimeBody) -> Result) -> Result? { nil }
}

extension JellyField: SoftBody {}

/// A soft body that behaves like a lump of slime rather than a jelly on a board.
///
/// The body is a lattice of particles over the pet's body box, in units of the body's height,
/// standing on the ground at y = 0. Nothing ties a particle to a fixed place: the body keeps its
/// shape by *shape matching* (each step, the best fit of its resting shape to where the particles
/// are is worked out, and every particle is drawn towards its place in that fit), and its size by
/// keeping the area of every cell of the lattice. So it moves as a whole, can be squashed but not
/// shrunk (pressed down, it spreads sideways), sways from a base that stays on the ground, hangs
/// and stretches when held up, falls when let go, and carries the momentum of a throw or a hop.
///
/// Positions are relative to the window. When the body moves along the ground by itself (thrown,
/// hopping), it is kept in the middle and the distance is handed out as `drift`, for the window to
/// move by.
struct SlimeBody: SoftBody {
    mutating func withSlime<Result>(_ change: (inout SlimeBody) -> Result) -> Result? { change(&self) }

    // MARK: Tuning

    /// Pulled down by this much, in body heights per second squared, while not standing.
    var gravity: Double = 16
    /// How firmly it holds its shape, in radians per second: about two and a half swings a second.
    var shapeFrequency: Double = 15
    /// How much of a squash or a stretch of the whole it lets stand, rather than pulling back from:
    /// the higher, the softer and slower the big movements.
    var softness: Double = 0.35
    /// How quickly movement inside the body dies down, per second: a slime is viscous, and swings
    /// back once or twice, not ten times.
    var viscosity: Double = 6
    /// How strongly every cell keeps its area, each step (0…1).
    var incompressibility: Double = 0.6
    /// How strongly neighbouring particles keep their distance, each step (0…1). Low: they only
    /// keep the lattice tidy; the shape is the shape matching's business.
    var cohesion: Double = 0.04
    /// How quickly the ground stops a particle sliding over it, per second.
    var friction: Double = 24
    /// The same while it slides after being thrown or knocked. Its own hops are not to go astray,
    /// however slippery the ground is.
    var glideFriction: Double = 24
    private var isGliding = false

    /// From 0, slippery, to 1, sticky.
    static func friction(for share: Double) -> Double { 0.8 * pow(75, share) }
    /// How much it rights itself when held by one point and hanging askew (0…1).
    var uprightness: Double = 0.55
    /// How far it is lifted when picked up, in body heights.
    var carryLift: Double = 0.3
    /// How quickly the air stops it swinging when it hangs from a hand, per second.
    var swingDamping: Double = 3.5
    /// How far, in body heights, its middle may swing out sideways from under the hand: the window
    /// has only so much room around it.
    var swingLimit: Double = 0.32
    /// Corrections so that a hop goes as high and as far as asked: the body loses some of its
    /// spring to its own softness, and slides on a little after landing.
    var hopRise: Double = 1.3
    var hopCarry: Double = 0.65

    // MARK: The lattice

    /// The drawing's warp grid, over the whole frame.
    let columns: Int
    let rows: Int
    /// Particles across and up the body box.
    let across: Int
    let up: Int
    /// The body's box in the frame, in frame units, and the box's width in body heights.
    private(set) var body = CGRect(x: 0.183, y: 0.164, width: 0.633, height: 0.515)
    private(set) var aspect: Double = 1.49
    /// The frame's height over the body's height: frame units to body heights, upwards.
    private var frameHeights: Double { 1 / Double(body.height) }

    private var rest: [SIMD2<Double>] = []
    private var mass: [Double] = []
    private var position: [SIMD2<Double>] = []
    private var velocity: [SIMD2<Double>] = []
    private var totalMass: Double = 1
    private var restCentre = SIMD2<Double>.zero
    private var edges: [(a: Int, b: Int, length: Double, weight: Double)] = []
    private var cells: [(a: Int, b: Int, c: Int, d: Int, area: Double)] = []
    private var base: [Int] = []

    // Shape matching, for the present target shape.
    private var targetOffsets: [SIMD2<Double>] = []
    private var quadratic: [[Double]] = []        // q~ of each particle (5 numbers)
    private var quadraticInverse: [[Double]] = [] // (Σ m q~ q~ᵀ)⁻¹, 5 × 5
    private var muscleApplied = Muscle()

    /// A shape the body is asked to take on by itself, around its middle: stretched up or squashed
    /// down (`stretch`, with the width following so that the area stays), or leaning (`lean`, how far
    /// the top goes sideways for each body height up).
    struct Muscle: Equatable {
        var widen: Double = 1
        var stretch: Double = 1
        var lean: Double = 0
    }
    /// What the scene wants the body to do (breathe, lean, stretch); set every frame.
    var muscle = Muscle()
    /// A crouch before a hop, laid over `muscle`.
    private var crouch: Double = 1

    // MARK: What holds it and moves it

    private var held: Int?
    private var heldSince: Double = 0
    private var lastWindowSpeed: CGVector?
    /// Body heights it has moved along the ground by itself and not yet handed out.
    private var pendingDrift: Double = 0
    /// Time not yet stepped through, less than a step.
    private var leftover: Double = 0
    private var wasTouchingGround = true
    private var sinceLanding: Double = 1
    private var airTime: Double = 0
    /// Set when the body has just come down on the ground; cleared by `takeLanding`.
    private(set) var landed = false
    private var hop: (dx: Double, height: Double, crouchLeft: Double)?

    static let step: Double = 1.0 / 240
    private static let velocityLimit: Double = 30

    init(columns: Int = 16, rows: Int = 16, across: Int = 11, up: Int = 8) {
        self.columns = columns
        self.rows = rows
        self.across = across
        self.up = up
        build()
    }

    /// Fits the lattice to the body's box in the frame (frame units) and the frame's size in points.
    mutating func configure(body box: CGRect, frame: CGSize) {
        guard box.width > 0, box.height > 0, frame.width > 0, frame.height > 0 else { return }
        let newAspect = Double(box.width * frame.width) / Double(box.height * frame.height)
        guard box != body || abs(newAspect - aspect) > 1e-6 else { return }
        body = box
        aspect = newAspect
        build()
    }

    // MARK: Building

    /// Where the drawn body is in its box (0…1 both ways): the dome of the bundled jelly, a flat base
    /// with rounded corners and a round top.
    static func isInside(_ s: Double, _ t: Double) -> Bool {
        guard s >= -0.001, s <= 1.001, t >= -0.001 else { return false }
        // The top: a cubic from (0, 0.235) through (0, 0.706) and (0.224, 1) to (0.5, 1), mirrored.
        let x = min(s, 1 - s)
        var top = 0.235
        var best = Double.infinity
        for k in 0...60 {
            let u = Double(k) / 60, w = 1 - u
            let bx = 3 * w * u * u * 0.224 + u * u * u * 0.5
            let by = w * w * w * 0.235 + 3 * w * w * u * 0.706 + 3 * w * u * u + u * u * u
            if abs(bx - x) < best { best = abs(bx - x); top = by }
        }
        return t <= top + 0.02
    }

    private mutating func build() {
        rest = []
        mass = []
        for j in 0..<up {
            for i in 0..<across {
                let s = Double(i) / Double(across - 1), t = Double(j) / Double(up - 1)
                rest.append(SIMD2(s * aspect, t))
                mass.append(Self.isInside(s, t) ? 1 : 0.15)
            }
        }
        position = rest
        velocity = Array(repeating: .zero, count: rest.count)
        totalMass = mass.reduce(0, +)
        restCentre = zip(rest, mass).reduce(SIMD2<Double>.zero) { $0 + $1.0 * $1.1 } / totalMass
        base = Array(0..<across)

        func index(_ i: Int, _ j: Int) -> Int { j * across + i }
        edges = []
        for j in 0..<up {
            for i in 0..<across {
                var pairs: [(Int, Int, Double)] = []
                if i + 1 < across { pairs.append((index(i, j), index(i + 1, j), 1)) }
                if j + 1 < up { pairs.append((index(i, j), index(i, j + 1), 1)) }
                if i + 1 < across, j + 1 < up {
                    pairs.append((index(i, j), index(i + 1, j + 1), 0.7))
                    pairs.append((index(i + 1, j), index(i, j + 1), 0.7))
                }
                for (a, b, weight) in pairs {
                    let solid = mass[a] >= 1 && mass[b] >= 1
                    edges.append((a, b, simd_length(rest[a] - rest[b]), weight * (solid ? 1 : 0.5)))
                }
            }
        }
        cells = []
        for j in 0..<(up - 1) {
            for i in 0..<(across - 1) {
                let corners = [index(i, j), index(i + 1, j), index(i + 1, j + 1), index(i, j + 1)]
                // Only cells of the body itself keep their area; the air around it gives way.
                guard corners.filter({ mass[$0] >= 1 }).count >= 3 else { continue }
                cells.append((corners[0], corners[1], corners[2], corners[3], Self.area(of: corners.map { rest[$0] })))
            }
        }
        muscleApplied = Muscle(widen: .nan)
        prepareShape()
        held = nil
        hop = nil
        crouch = 1
        pendingDrift = 0
        landed = false
        wasTouchingGround = true
        atRest = true
    }

    private static func area(of polygon: [SIMD2<Double>]) -> Double {
        var sum = 0.0
        for k in polygon.indices {
            let a = polygon[k], b = polygon[(k + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    /// The resting shape as the muscles have it just now, and what shape matching needs of it.
    private mutating func prepareShape() {
        let wanted = Muscle(widen: muscle.widen / crouch.squareRoot(), stretch: muscle.stretch * crouch, lean: muscle.lean)
        guard wanted != muscleApplied else { return }
        muscleApplied = wanted
        targetOffsets = rest.map { r in
            let q = r - restCentre
            // Leaning goes with height above the ground, so that the base stays where it is.
            return SIMD2(q.x * wanted.widen + wanted.lean * r.y * wanted.stretch, q.y * wanted.stretch)
        }
        // Re-centred, so that the muscles never move the body as a whole.
        let centre = zip(targetOffsets, mass).reduce(SIMD2<Double>.zero) { $0 + $1.0 * $1.1 } / totalMass
        targetOffsets = targetOffsets.map { $0 - centre }
        // The lattice keeps the shape asked for, not the one at rest.
        for index in edges.indices {
            edges[index].length = simd_length(targetOffsets[edges[index].a] - targetOffsets[edges[index].b])
        }
        quadratic = targetOffsets.map { [$0.x, $0.y, $0.x * $0.x, $0.y * $0.y, $0.x * $0.y] }
        var sum = Array(repeating: Array(repeating: 0.0, count: 5), count: 5)
        for (k, q) in quadratic.enumerated() {
            for a in 0..<5 { for b in 0..<5 { sum[a][b] += mass[k] * q[a] * q[b] } }
        }
        quadraticInverse = Self.inverse(sum) ?? Array(repeating: Array(repeating: 0.0, count: 5), count: 5)
    }

    private static func inverse(_ matrix: [[Double]]) -> [[Double]]? {
        let n = matrix.count
        var a = matrix
        var result = (0..<n).map { row in (0..<n).map { $0 == row ? 1.0 : 0.0 } }
        for column in 0..<n {
            guard let pivot = (column..<n).max(by: { abs(a[$0][column]) < abs(a[$1][column]) }),
                  abs(a[pivot][column]) > 1e-12 else { return nil }
            a.swapAt(column, pivot)
            result.swapAt(column, pivot)
            let scale = 1 / a[column][column]
            for k in 0..<n { a[column][k] *= scale; result[column][k] *= scale }
            for row in 0..<n where row != column {
                let factor = a[row][column]
                guard factor != 0 else { continue }
                for k in 0..<n { a[row][k] -= factor * a[column][k]; result[row][k] -= factor * result[column][k] }
            }
        }
        return result
    }

    // MARK: State

    var isActive: Bool {
        held != nil || hop != nil || muscle != Muscle() || muscleApplied != Muscle() || !atRest
    }
    /// Cleared whenever anything moves it; set once it has come back to rest exactly.
    private var atRest = true

    var largestOffset: CGFloat {
        CGFloat(zip(position, rest).map { max(abs($0.x - $1.x) / aspect * Double(body.width), abs($0.y - $1.y) * Double(body.height)) }.max() ?? 0)
    }

    /// Whether no part of it touches the ground.
    var isAirborne: Bool { !position.contains { $0.y <= 1e-4 } }
    var isHeld: Bool { held != nil }

    /// How high its lowest point is off the ground, in body heights.
    var heightOffGround: Double { max(position.map(\.y).min() ?? 0, 0) }

    /// How wide its base is against its width at rest: above 1 when squashed flat.
    var baseSpread: Double {
        let xs = base.map { position[$0].x }
        guard let low = xs.min(), let high = xs.max(), aspect > 0 else { return 1 }
        return (high - low) / aspect
    }

    /// Hands out the distance moved by itself along the ground since the last call, in body heights.
    mutating func takeDrift() -> Double {
        defer { pendingDrift = 0 }
        return pendingDrift
    }

    /// Whether it has come down on the ground since the last call.
    mutating func takeLanding() -> Bool {
        defer { landed = false }
        return landed
    }

    // MARK: What is done to it

    mutating func calmDown() {
        position = rest
        velocity = velocity.map { _ in .zero }
        held = nil
        hop = nil
        crouch = 1
        pendingDrift = 0
        atRest = true
    }

    /// A point of the frame (0…1 from its bottom-left), in body heights from the base's left end.
    private func bodyPoint(_ unit: CGPoint) -> SIMD2<Double> {
        SIMD2((Double(unit.x) - Double(body.minX)) / Double(body.width) * aspect,
              (Double(unit.y) - Double(body.minY)) / Double(body.height))
    }

    mutating func poke(at unit: CGPoint, strength: CGFloat) {
        atRest = false
        let at = bodyPoint(unit)
        for k in position.indices where k != held {
            let apart = rest[k] - at
            let falloff = exp(-simd_length_squared(apart) / 0.12)
            velocity[k].y -= Double(strength) * 1.5 * falloff
            velocity[k].x += Double(strength) * 0.45 * falloff * (apart.x >= 0 ? 1 : -1)
        }
    }

    /// A jolt from above, as after landing or when it fidgets: the higher up, the harder.
    mutating func bump(downwards speed: CGFloat) {
        atRest = false
        for k in position.indices where k != held {
            velocity[k].y -= Double(speed) * 1.1 * rest[k].y
        }
    }

    mutating func hold(at unit: CGPoint) {
        let at = bodyPoint(unit)
        var nearest = 0, best = Double.infinity
        for k in rest.indices where mass[k] >= 1 {
            let distance = simd_length(rest[k] - at)
            if distance < best { best = distance; nearest = k }
        }
        held = nearest
        heldSince = 0
        hop = nil
        crouch = 1
    }

    /// Let go: it falls, and carries on with `velocity` (body heights per second), the speed of the
    /// hand that let go of it.
    mutating func release(velocity thrown: SIMD2<Double> = .zero) {
        atRest = false
        held = nil
        isGliding = thrown.x != 0
        for k in velocity.indices { velocity[k] += thrown }
        lastWindowSpeed = nil
    }

    mutating func settleOntoTheGround() { release() }

    /// Hops `dx` body heights along the ground (0 to hop on the spot), `height` high: a crouch,
    /// then a spring up and away.
    mutating func startHop(dx: Double, height: Double) {
        guard held == nil, hop == nil, !isAirborne else { return }
        isGliding = false
        hop = (dx, height, 0.13)
    }

    /// Ran into the edge of the screen: it bounces back off it, losing most of its speed, and the
    /// side that hit it is squashed flat for a moment.
    mutating func hitWall() {
        atRest = false
        var mean = 0.0
        for k in velocity.indices { mean += mass[k] * velocity[k].x }
        mean /= totalMass
        for k in velocity.indices { velocity[k].x -= mean * 1.4 }
    }

    /// How fast it is going along the ground, to the right, in body heights per second.
    var speedAlong: Double {
        var along = 0.0
        for k in velocity.indices { along += mass[k] * velocity[k].x }
        return along / totalMass
    }

    /// Knocked by something: it goes flying at this speed, on top of what it was doing.
    mutating func knock(by speed: SIMD2<Double>) {
        atRest = false
        hop = nil
        isGliding = true
        for k in velocity.indices { velocity[k] += speed }
    }

    /// Whether it is standing still enough to hop: on the ground, not held, not about to hop, and
    /// not just landed.
    var canHop: Bool {
        guard held == nil, hop == nil, !isAirborne, sinceLanding > 0.12 else { return false }
        var along = 0.0
        for k in velocity.indices { along += mass[k] * velocity[k].x }
        return abs(along / totalMass) < 0.15
    }

    // MARK: Simulation

    mutating func advance(by duration: TimeInterval, windowVelocity: CGVector?, bodySize: CGSize) {
        let whole = min(max(duration, 0), 0.1)
        guard whole > 0 else { return }
        sinceLanding += whole
        let bodyHeight = Double(bodySize.height) * Double(body.height)

        var push = SIMD2<Double>.zero
        if let windowVelocity, bodyHeight > 0 {
            let share = 1 - exp(-whole / (1.0 / 45))
            let speed = lastWindowSpeed.map { previous in
                CGVector(dx: previous.dx + (windowVelocity.dx - previous.dx) * share,
                         dy: previous.dy + (windowVelocity.dy - previous.dy) * share)
            }
            if let speed, let previous = lastWindowSpeed {
                push = SIMD2(-Double(speed.dx - previous.dx) / whole / bodyHeight,
                             -Double(speed.dy - previous.dy) / whole / bodyHeight)
            }
            lastWindowSpeed = speed ?? windowVelocity
        } else {
            lastWindowSpeed = nil
        }

        // Only a hand moving it shakes it: when it is not held, the window only moves because the
        // body has moved itself.
        if held == nil { push = .zero }
        guard push != .zero || isActive else {
            leftover = 0
            return
        }
        // Always whole steps of the same length; what is left of the frame waits for the next one.
        // A sliver of a step would turn the constraints' small corrections into huge speeds.
        leftover += whole
        while leftover >= Self.step {
            leftover -= Self.step
            step(Self.step, push: push)
        }
        settleIfStill(whole)
    }

    /// Once it has nearly stopped, it is eased back into its resting shape and then left alone, so
    /// that the ground's grip cannot keep it a hair out of shape (and being worked out) for ever.
    private mutating func settleIfStill(_ duration: Double) {
        guard held == nil, hop == nil, muscleApplied == Muscle() else { return }
        let fastest = velocity.map { simd_length($0) }.max() ?? 0
        let furthest = zip(position, rest).map { simd_length($0 - $1) }.max() ?? 0
        guard fastest < 0.05, furthest < 0.02 else { return }
        if furthest < 5e-4 {
            position = rest
            velocity = velocity.map { _ in .zero }
            atRest = true
            return
        }
        let share = min(1, 5 * duration)
        for k in position.indices { position[k] += (rest[k] - position[k]) * share }
    }

    private mutating func step(_ h: Double, push: SIMD2<Double>) {
        atRest = false
        // A hop: crouch first, then spring off.
        if var current = hop {
            current.crouchLeft -= h
            crouch = 0.8
            if current.crouchLeft <= 0 {
                crouch = 1
                let rise = (2 * gravity * current.height).squareRoot() * hopRise
                let flight = 2 * rise / gravity
                for k in velocity.indices {
                    // The top springs off a little faster than the base: it stretches as it leaves.
                    velocity[k].y += rise * (0.85 + 0.3 * rest[k].y)
                    velocity[k].x += current.dx * hopCarry / flight
                }
                hop = nil
            } else {
                hop = current
            }
        }
        prepareShape()

        if let held {
            heldSince += h
            let t = min(heldSince / 0.2, 1)
            let eased = 1 - pow(1 - t, 3)
            position[held] = rest[held] + SIMD2(0, carryLift * eased)
            velocity[held] = .zero
        }

        // Gravity counts for as much of the base as is off the ground: standing, the resting shape
        // already is how it sits under its own weight.
        let touching = base.filter { position[$0].y <= 1e-4 }.count
        let weight = held != nil ? 1 : Double(base.count - touching) / Double(base.count)
        let fall = SIMD2(0, -gravity * weight) + push

        // Shape matching.
        var centre = SIMD2<Double>.zero
        for k in position.indices { centre += mass[k] * position[k] }
        centre /= totalMass
        var apq = Array(repeating: SIMD2<Double>.zero, count: 5)  // columns of A_pq~ (2 × 5)
        for k in position.indices {
            let p = (position[k] - centre) * mass[k]
            let q = quadratic[k]
            for c in 0..<5 { apq[c] += p * q[c] }
        }
        var a = Array(repeating: SIMD2<Double>.zero, count: 5)   // columns of A~ = A_pq~ · A_qq~
        for c in 0..<5 { for r in 0..<5 { a[c] += apq[r] * quadraticInverse[r][c] } }
        // The linear part keeps the area: squashed, it is wider.
        let det = a[0].x * a[1].y - a[1].x * a[0].y
        if det > 1e-6 {
            let scale = 1 / det.squareRoot()
            a[0] *= scale
            a[1] *= scale
        }
        // It rights itself: a slime does not roll over like a wheel. Held up by one point it hangs
        // askew a little more.
        let angle = atan2(apq[0].y - apq[1].x, apq[0].x + apq[1].y) * (1 - (held != nil ? uprightness : 0.85))
        let (sine, cosine) = (sin(angle), cos(angle))

        let pull = pow(shapeFrequency * h, 2)
        var mean = SIMD2<Double>.zero
        for k in velocity.indices { mean += mass[k] * velocity[k] }
        mean /= totalMass
        let settle = 1 - exp(-viscosity * h)
        let swingKeep = exp(-swingDamping * h)
        for k in position.indices where k != held {
            let q = quadratic[k], o = targetOffsets[k]
            var soft = SIMD2<Double>.zero
            for c in 0..<5 { soft += a[c] * q[c] }
            let rigid = SIMD2(cosine * o.x - sine * o.y, sine * o.x + cosine * o.y)
            let goal = centre + softness * soft + (1 - softness) * rigid
            var v = velocity[k] + pull * (goal - position[k]) / h + fall * h
            v -= settle * (v - mean)
            if held != nil { v *= swingKeep }
            velocity[k] = simd_clamp(v, SIMD2(repeating: -Self.velocityLimit), SIMD2(repeating: Self.velocityLimit))
        }

        let before = position
        for k in position.indices where k != held { position[k] += velocity[k] * h }

        for _ in 0..<2 {
            keepDistances()
            keepAreas()
            onTheGround(before: before, h: h)
        }
        if let held { limitSwing(from: held) }
        keepInFrame()
        for k in position.indices where k != held { velocity[k] = (position[k] - before[k]) / h }

        let touchingNow = !isAirborne
        if touchingNow {
            // A moment off the ground counts as a landing; a sliver of a bounce does not.
            if !wasTouchingGround, airTime > 0.06 { landed = true; sinceLanding = 0 }
            airTime = 0
        } else {
            airTime += h
        }
        wasTouchingGround = touchingNow

        // Moving along the ground by itself: kept in the middle, the distance handed out. The
        // middle is its centre of mass, which only a push from outside can move: whatever it does
        // with its own shape (leaning, squashing) leaves it where it is.
        if held == nil {
            var centreNow = SIMD2<Double>.zero
            for k in position.indices { centreNow += mass[k] * position[k] }
            let shift = centreNow.x / totalMass - restCentre.x
            if abs(shift) > 1e-9 {
                for k in position.indices { position[k].x -= shift }
                pendingDrift += shift
            }
        }
    }

    private mutating func limitSwing(from held: Int) {
        var centre = SIMD2<Double>.zero
        for k in position.indices { centre += mass[k] * position[k] }
        let out = (centre.x / totalMass - position[held].x) - (restCentre.x - rest[held].x)
        let over = abs(out) - swingLimit
        guard over > 0 else { return }
        let back = over * (out > 0 ? 1 : -1)
        // Pulled back in proportion to the distance below the hand, as a swing turns about it.
        let drop = max(position[held].y - (position.map(\.y).min() ?? 0), 1e-6)
        for k in position.indices where k != held {
            let below = max(position[held].y - position[k].y, 0) / drop
            position[k].x -= back * 2 * below
        }
    }

    /// Nothing of it may leave the frame it is drawn in: what went past the edge would be cut off.
    private mutating func keepInFrame() {
        let inset = 0.03
        let left = -Double(body.minX) / Double(body.width) * aspect + inset
        let right = aspect + Double(1 - body.maxX) / Double(body.width) * aspect - inset
        let top = Double(1 - body.minY) / Double(body.height) - inset
        let bottom = -Double(body.minY) / Double(body.height) + inset
        for k in position.indices {
            position[k].x = min(max(position[k].x, left), right)
            position[k].y = min(max(position[k].y, bottom), top)
        }
    }

    private mutating func keepDistances() {
        for edge in edges {
            let a = edge.a, b = edge.b
            let wa = a == held ? 0.0 : 1.0, wb = b == held ? 0.0 : 1.0
            guard wa + wb > 0 else { continue }
            let d = position[b] - position[a]
            let length = simd_length(d)
            guard length > 1e-9 else { continue }
            let correction = (length - edge.length) / length * cohesion * edge.weight / (wa + wb)
            position[a] += d * correction * wa
            position[b] -= d * correction * wb
        }
    }

    private mutating func keepAreas() {
        let held = self.held ?? -1
        for cell in cells {
            let corners = (cell.a, cell.b, cell.c, cell.d)
            let p0 = position[corners.0], p1 = position[corners.1], p2 = position[corners.2], p3 = position[corners.3]
            let area = (p0.x * p1.y - p1.x * p0.y + p1.x * p2.y - p2.x * p1.y
                        + p2.x * p3.y - p3.x * p2.y + p3.x * p0.y - p0.x * p3.y) / 2
            let error = area - cell.area
            guard abs(error) > 1e-9 else { continue }
            // How the area grows as each corner moves: outwards, across the corner.
            func gradient(_ next: SIMD2<Double>, _ previous: SIMD2<Double>, _ index: Int) -> SIMD2<Double> {
                index == held ? .zero : SIMD2(next.y - previous.y, previous.x - next.x) / 2
            }
            let g0 = gradient(p1, p3, corners.0), g1 = gradient(p2, p0, corners.1)
            let g2 = gradient(p3, p1, corners.2), g3 = gradient(p0, p2, corners.3)
            let sum = simd_length_squared(g0) + simd_length_squared(g1) + simd_length_squared(g2) + simd_length_squared(g3)
            guard sum > 1e-12 else { continue }
            let lambda = -error / sum * incompressibility
            position[corners.0] += g0 * lambda
            position[corners.1] += g1 * lambda
            position[corners.2] += g2 * lambda
            position[corners.3] += g3 * lambda
        }
    }

    private mutating func onTheGround(before: [SIMD2<Double>], h: Double) {
        let grip = 1 - exp(-(isGliding ? glideFriction : friction) * h)
        // Held up, it hangs in the air: the ground is wherever it is put down.
        guard held == nil else { return }
        // Sliding over the ground slows it down as a whole; the base may still spread out or draw
        // in under it, as a lump of slime settles back into its shape.
        var slid = 0.0, touching = 0
        for k in position.indices where position[k].y <= 0 {
            position[k].y = 0
            slid += position[k].x - before[k].x
            touching += 1
        }
        guard touching > 0 else { return }
        let back = slid / Double(touching) * grip
        for k in position.indices where position[k].y <= 0 { position[k].x -= back }
    }

    // MARK: Drawing

    func warpGeometry() -> SKWarpGeometryGrid {
        var source: [vector_float2] = []
        var destination: [vector_float2] = []
        let count = (columns + 1) * (rows + 1)
        source.reserveCapacity(count)
        destination.reserveCapacity(count)
        let toFrame = SIMD2(Double(body.width) / aspect, Double(body.height))
        for row in 0...rows {
            for column in 0...columns {
                let fx = Double(column) / Double(columns), fy = Double(row) / Double(rows)
                let s = min(max((fx - Double(body.minX)) / Double(body.width), 0), 1)
                let t = min(max((fy - Double(body.minY)) / Double(body.height), 0), 1)
                let gx = s * Double(across - 1), gy = t * Double(up - 1)
                let i = min(Int(gx), across - 2), j = min(Int(gy), up - 2)
                let u = gx - Double(i), v = gy - Double(j)
                func moved(_ i: Int, _ j: Int) -> SIMD2<Double> { position[j * across + i] - rest[j * across + i] }
                // Outside the body's box the movement fades out towards the frame's edge, which stays
                // where it is: the drawing is never pulled out of its frame.
                func fade(_ f: Double, _ low: CGFloat, _ high: CGFloat) -> Double {
                    if f < Double(low) { return low > 0 ? f / Double(low) : 1 }
                    if f > Double(high) { return high < 1 ? (1 - f) / (1 - Double(high)) : 1 }
                    return 1
                }
                let d = ((1 - u) * (1 - v) * moved(i, j) + u * (1 - v) * moved(i + 1, j)
                    + (1 - u) * v * moved(i, j + 1) + u * v * moved(i + 1, j + 1))
                    * fade(fx, body.minX, body.maxX) * fade(fy, body.minY, body.maxY)
                source.append(vector_float2(Float(fx), Float(fy)))
                destination.append(vector_float2(Float(fx + d.x * toFrame.x), Float(fy + d.y * toFrame.y)))
            }
        }
        return SKWarpGeometryGrid(__columns: columns, rows: rows, sourcePositions: source, destPositions: destination)
    }

    // MARK: For tests and tuning

    /// The particles, in body heights from the base's left end.
    var particles: [SIMD2<Double>] { position }
    var restingParticles: [SIMD2<Double>] { rest }
    /// The area of the body (its cells that keep their area), against its area at rest.
    var areaRatio: Double {
        let now = cells.reduce(0) { $0 + Self.area(of: [$1.a, $1.b, $1.c, $1.d].map { position[$0] }) }
        let then = cells.reduce(0) { $0 + $1.area }
        return then > 0 ? now / then : 1
    }
}
