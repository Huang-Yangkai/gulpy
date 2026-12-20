import CoreGraphics
import SpriteKit
import XCTest
@testable import DesktopPet

final class JellyFieldTests: XCTestCase {
    private let body = CGSize(width: 150, height: 210)
    private let still = CGVector(dx: 0, dy: 0)
    /// The grid the body is made of.
    private let columns = JellyField().columns
    private let rows = JellyField().rows
    private var pointsPerRow: Int { columns + 1 }

    private func row(_ jelly: JellyField, _ index: Int) -> ArraySlice<JellyField.Point> {
        jelly.points[(index * pointsPerRow)..<((index + 1) * pointsPerRow)]
    }

    /// The furthest any point has swung to the right, as a fraction of the body's width.
    private func furthestRight(_ jelly: JellyField) -> CGFloat {
        jelly.points.map(\.offset.x).max() ?? 0
    }

    /// Runs frames of 1/60 s. `velocity(frame)` is how fast the window moves, in points per second.
    private func drive(_ jelly: inout JellyField, frames: Int, _ velocity: (Int) -> CGVector) {
        for frame in 0..<frames {
            jelly.advance(by: 1.0 / 60, windowVelocity: velocity(frame), bodySize: body)
        }
    }

    /// A body whose window is known to be at rest, so that acceleration can be measured from here.
    private func resting(heldAt point: CGPoint? = nil) -> JellyField {
        var jelly = JellyField()
        drive(&jelly, frames: 3) { _ in still }
        if let point { jelly.hold(at: point) }
        return jelly
    }

    func testRestsInItsOwnShape() {
        let jelly = JellyField()

        XCTAssertEqual(jelly.points.count, (columns + 1) * (rows + 1))
        XCTAssertFalse(jelly.isActive)
        XCTAssertTrue(jelly.points.allSatisfy { $0.offset == .zero })
        XCTAssertTrue(row(jelly, 0).allSatisfy(\.isPinned), "its feet hold it to the ground")
        XCTAssertTrue(jelly.points.dropFirst(pointsPerRow).allSatisfy { !$0.isPinned })
        _ = jelly.warpGeometry()   // builds without trouble when nothing is deformed
    }

    func testASuddenSweepLeavesTheBodyBehindWhichThenSwingsBackAndSettles() {
        var jelly = resting()

        // The mouse sweeps 30 points to the right within a single frame.
        drive(&jelly, frames: 1) { _ in CGVector(dx: 30 * 60, dy: 0) }

        XCTAssertEqual(row(jelly, 0).map(\.offset.x), Array(repeating: 0, count: pointsPerRow), "the feet went with it")
        XCTAssertTrue(jelly.points.dropFirst(pointsPerRow).allSatisfy { $0.offset.x < -0.01 }, "the rest was left behind")
        XCTAssertTrue(jelly.isActive)

        // It swings back, overshoots its shape, and calms down within a few seconds. Watched frame
        // by frame, because the overshoot is over long before the end.
        var furthest = furthestRight(jelly)
        for _ in 0..<(6 * 60) {
            jelly.advance(by: 1.0 / 60, windowVelocity: still, bodySize: body)
            furthest = max(furthest, furthestRight(jelly))
        }
        XCTAssertGreaterThan(furthest, 0.01, "it swings past its own shape before settling")
        XCTAssertFalse(jelly.isActive, "and it does come to rest")
    }

    func testTheBodyBendsBecauseTheFeetStayPut() {
        var jelly = resting()
        drive(&jelly, frames: 1) { _ in CGVector(dx: 30 * 60, dy: 0) }
        drive(&jelly, frames: 2) { _ in still }

        // Compared inside the body: the outermost row and column of the grid are kept near their
        // place on purpose (they are the edge of the drawing, not of the pet).
        let justAboveTheFeet = row(jelly, 1).map { abs($0.offset.x) }.reduce(0, +) / CGFloat(pointsPerRow)
        let topOfTheBody = row(jelly, rows * 5 / 8).map { abs($0.offset.x) }.reduce(0, +) / CGFloat(pointsPerRow)
        XCTAssertGreaterThan(topOfTheBody, 0.01)
        XCTAssertLessThan(justAboveTheFeet, topOfTheBody, "held at the bottom, it lags most at the top")
    }

    func testSquashingItMakesItBulgeOutwards() {
        var jelly = JellyField()

        jelly.bump(downwards: 4)
        for _ in 0..<8 { jelly.advance(by: 1.0 / 120, windowVelocity: still, bodySize: body) }

        let top = row(jelly, rows)
        XCTAssertTrue(top.allSatisfy { $0.offset.y < -0.001 }, "the top went down: squashed")
        let rightSide = jelly.points.filter { $0.rest.x > 0.6 && $0.rest.y > 0 && $0.rest.y < 0.6 }
        XCTAssertTrue(rightSide.contains { $0.offset.x > 0.0003 }, "and the sides bulge out")
    }

    func testAnEvenDragBarelyTouchesIt() {
        // Only a change of speed deforms a body. Once the hand is up to speed, nothing happens,
        // however fast it goes.
        for pointsPerFrame in [5.0, 12.0] {
            var jelly = resting()
            drive(&jelly, frames: 4 * 60) { _ in CGVector(dx: pointsPerFrame * 60, dy: 0) }
            // Five seconds in, the small bump from setting off has long died away; what is left
            // would be a lag that grows with the speed, and there is none.
            XCTAssertLessThan(jelly.largestOffset, 0.001, "dragging at \(pointsPerFrame) points a frame")
        }

        // Mouse positions arrive unevenly: on an even drag one frame shows twice the step and the
        // next none. That must not read as the hand speeding up and slowing up all the time.
        var uneven = resting()
        drive(&uneven, frames: 4 * 60) { $0 % 2 == 0 ? CGVector(dx: 20 * 60, dy: 0) : still }
        // A faint tremble is left over (a fifth of a percent of the body: well under a point on
        // screen), instead of the sway that taking every frame at face value would produce.
        XCTAssertLessThan(uneven.largestOffset, 0.004)
    }

    func testViolentShakingNeverTearsIt() {
        var jelly = resting()
        var worst: CGFloat = 0
        for frame in 0..<(3 * 60) {
            let speed = frame % 2 == 0 ? CGVector(dx: 9000, dy: -5000) : CGVector(dx: -9000, dy: 5000)
            jelly.advance(by: 1.0 / 60, windowVelocity: speed, bodySize: body)
            worst = max(worst, jelly.largestOffset)
            XCTAssertTrue(jelly.points.allSatisfy { $0.offset.x.isFinite && $0.offset.y.isFinite })
        }
        XCTAssertLessThanOrEqual(worst, JellyField.offsetLimit)
        XCTAssertGreaterThan(worst, 0.1, "it really is being shaken")

        drive(&jelly, frames: 6 * 60) { _ in still }
        XCTAssertFalse(jelly.isActive)
    }

    func testCarriedFromOnePointTheRestHangsFromIt() {
        var jelly = resting(heldAt: CGPoint(x: 0.5, y: 0.95))

        XCTAssertEqual(jelly.points.filter(\.isPinned).count, 1, "held at one point only")
        XCTAssertTrue(row(jelly, 0).allSatisfy { !$0.isPinned }, "the feet have left the ground")
        let held = jelly.points.firstIndex(where: \.isPinned)!

        drive(&jelly, frames: 1) { _ in CGVector(dx: 60 * 60, dy: 0) }
        XCTAssertEqual(jelly.points[held].offset, .zero, "the point that is held went with the mouse")
        XCTAssertTrue(jelly.points.enumerated().filter { $0.offset != held }.allSatisfy { $0.element.offset.x < 0 },
                      "everything else was left behind")
        XCTAssertTrue(row(jelly, 3).dropFirst(2).dropLast(2).allSatisfy { $0.offset.x < -0.1 },
                      "the middle of the body most of all (its ends stay near the edge of the drawing)")

        // It follows from where it is held: the row right under the held point stays closer to its
        // place than the middle of the body does. Compared over a stretch of the swinging, since
        // single moments catch different parts at different phases of it.
        var nearTotal: CGFloat = 0, farTotal: CGFloat = 0
        for _ in 0..<120 {
            jelly.advance(by: 1.0 / 240, windowVelocity: still, bodySize: body)
            nearTotal += row(jelly, rows - 1).map { abs($0.offset.x) }.reduce(0, +)
            farTotal += row(jelly, 3).map { abs($0.offset.x) }.reduce(0, +)
        }
        XCTAssertGreaterThan(farTotal, 0)
        XCTAssertLessThan(nearTotal, farTotal * 0.8)
    }

    func testStandingPutsTheFeetBackOnTheGround() {
        var jelly = JellyField()
        jelly.hold(at: CGPoint(x: 0.2, y: 0.9))

        jelly.stand()

        XCTAssertTrue(row(jelly, 0).allSatisfy(\.isPinned))
        XCTAssertTrue(row(jelly, 0).allSatisfy { $0.offset == .zero && $0.velocity == .zero })
        XCTAssertTrue(jelly.points.dropFirst(pointsPerRow).allSatisfy { !$0.isPinned })
    }

    func testPokePushesTheNeighbourhoodDownAndAway() {
        var jelly = JellyField()

        jelly.poke(at: CGPoint(x: 0.5, y: 0.75), strength: 3)

        let left = jelly.points.first { $0.rest == CGPoint(x: CGFloat(columns / 2 - 1) / CGFloat(columns), y: 0.75) }!
        let right = jelly.points.first { $0.rest == CGPoint(x: CGFloat(columns / 2 + 1) / CGFloat(columns), y: 0.75) }!
        XCTAssertLessThan(left.velocity.y, -0.5, "pushed down")
        XCTAssertLessThan(left.velocity.x, 0, "and away from the finger: to the left on its left")
        XCTAssertEqual(right.velocity.x, -left.velocity.x, accuracy: 0.001, "to the right on its right, just as far")
        XCTAssertEqual(right.velocity.y, left.velocity.y, accuracy: 0.001)
        XCTAssertTrue(row(jelly, 0).allSatisfy { $0.velocity == .zero }, "the feet on the ground do not move")
    }

    func testDampingTakesEnergyOutNeverPutsItIn() {
        var jelly = resting()

        drive(&jelly, frames: 1) { _ in CGVector(dx: 20 * 60, dy: 0) }

        // Every swing must be smaller than the one before it.
        var previousPeak: CGFloat = .greatestFiniteMagnitude
        var rising = false
        var peak: CGFloat = 0
        for _ in 0..<(6 * 240) {
            jelly.advance(by: 1.0 / 240, windowVelocity: still, bodySize: body)
            let now = jelly.largestOffset
            if now > peak {
                peak = now
                rising = true
            } else if rising {
                XCTAssertLessThanOrEqual(peak, previousPeak + 0.0005, "each swing is smaller than the last")
                previousPeak = peak
                peak = now
                rising = false
            }
        }
        XCTAssertFalse(jelly.isActive)
    }

    func testTheFrameRateDoesNotChangeTheMotion() {
        // The hand speeds up to 600 points a second for a fifth of a second, then stops again.
        // What comes out is how far the body is thrown and whether it comes to rest: single
        // moments are not compared, because a tiny difference in timing shifts the whole swing.
        func run(framesPerSecond: Int) -> (peak: CGFloat, atRest: Bool) {
            var jelly = JellyField()
            let frame = 1.0 / Double(framesPerSecond)
            var peak: CGFloat = 0
            for index in 0..<(6 * framesPerSecond) {
                let time = Double(index) / Double(framesPerSecond)
                let speed = time >= 0.3 && time < 0.5 ? CGVector(dx: 600, dy: 0) : still
                jelly.advance(by: frame, windowVelocity: speed, bodySize: body)
                peak = max(peak, jelly.largestOffset)
            }
            return (peak, !jelly.isActive)
        }

        let at60 = run(framesPerSecond: 60)
        XCTAssertGreaterThan(at60.peak, 0.03, "the sweep does throw it")
        XCTAssertTrue(at60.atRest, "and it has come to rest")

        let at30 = run(framesPerSecond: 30)
        XCTAssertEqual(at30.peak, at60.peak, accuracy: 0.004)
        XCTAssertTrue(at30.atRest)
    }

    func testViolentShakingNeverPullsTheEdgeOfTheGridIntoThePet() {
        var jelly = resting(heldAt: CGPoint(x: 0.5, y: 0.5))
        var worstEdge: CGFloat = 0
        for frame in 0..<(2 * 60) {
            let sign: CGFloat = frame % 4 < 2 ? 1 : -1
            jelly.advance(by: 1.0 / 60, windowVelocity: CGVector(dx: sign * 9000, dy: -sign * 7000), bodySize: body)
            for index in jelly.points.indices {
                let row = index / (columns + 1), column = index % (columns + 1)
                if row == 0 || row == rows || column == 0 || column == columns {
                    worstEdge = max(worstEdge, abs(jelly.points[index].offset.x), abs(jelly.points[index].offset.y))
                }
            }
        }
        XCTAssertLessThanOrEqual(worstEdge, JellyField.edgeSlack + 0.0001)
        XCTAssertGreaterThan(jelly.largestOffset, 0.05, "while the body itself is being thrown about")
    }

    func testForgettingTheWindowMotionStartsMeasuringAnew() {
        var jelly = resting()
        drive(&jelly, frames: 1) { _ in CGVector(dx: 30 * 60, dy: 0) }
        jelly.calmDown()

        // Being moved to another place is not a shake: the next frame only sets a new starting point.
        jelly.forgetWindowMotion()
        drive(&jelly, frames: 1) { _ in CGVector(dx: 30 * 60, dy: 0) }

        XCTAssertTrue(jelly.points.allSatisfy { $0.offset == .zero }, "nothing felt")
    }
}
