import XCTest
import simd
@testable import DesktopPet

final class SlimeBodyTests: XCTestCase {
    /// The bundled pet's frame at the normal size, in points.
    private let frame = CGSize(width: 217.4, height: 179.4)

    /// Runs `body` for `seconds` at about 60 frames a second, with frames a little uneven as they are
    /// on screen; returns how far it moved itself along the ground, in body heights.
    @discardableResult
    private func run(_ body: inout SlimeBody, _ seconds: Double, every: (SlimeBody) -> Void = { _ in }) -> Double {
        var time = 0.0, drift = 0.0, frameNumber = 0
        while time < seconds {
            let step = 1.0 / 60 + (frameNumber % 3 == 0 ? 0.0011 : -0.0004)
            body.advance(by: step, windowVelocity: .zero, bodySize: frame)
            drift += body.takeDrift()
            every(body)
            time += step
            frameNumber += 1
        }
        return drift
    }

    /// Height and width of the body: top middle over bottom middle, and the third row across.
    private func size(_ body: SlimeBody) -> (height: Double, width: Double) {
        let p = body.particles, across = body.across, up = body.up
        let row = (0..<across).map { p[2 * across + $0].x }
        return (p[(up - 1) * across + across / 2].y - p[across / 2].y, row.max()! - row.min()!)
    }

    func testStartsAtRestAndStaysThere() {
        var body = SlimeBody()
        XCTAssertFalse(body.isActive)
        run(&body, 1)
        XCTAssertFalse(body.isActive)
        XCTAssertEqual(body.largestOffset, 0)
    }

    func testSquashedItSpreadsOutRatherThanShrinking() {
        var body = SlimeBody()
        let rest = size(body)
        body.bump(downwards: 2.4)
        var flattest = rest, smallestArea = 1.0
        run(&body, 1.5) { now in
            let s = self.size(now)
            if s.height < flattest.height { flattest = s }
            smallestArea = min(smallestArea, now.areaRatio)
        }
        XCTAssertLessThan(flattest.height, rest.height * 0.96, "it is squashed")
        XCTAssertGreaterThan(flattest.width, rest.width * 1.04, "and bulges out sideways")
        XCTAssertGreaterThan(smallestArea, 0.96, "without losing its size")
    }

    func testComesBackToRestAndStopsBeingWorkedOut() {
        var body = SlimeBody()
        body.bump(downwards: 3)
        body.poke(at: CGPoint(x: 0.4, y: 0.5), strength: 4)
        let drift = run(&body, 4)
        XCTAssertFalse(body.isActive)
        XCTAssertEqual(body.largestOffset, 0)
        XCTAssertLessThan(abs(drift), 0.05, "a poke does not send it off along the ground")
    }

    func testAPokeLeavesAVisibleDent() {
        var body = SlimeBody()
        body.poke(at: CGPoint(x: 0.5, y: 0.4), strength: 4)
        var deepest: CGFloat = 0
        run(&body, 1) { deepest = max(deepest, $0.largestOffset) }
        XCTAssertGreaterThan(deepest, 0.03)
        XCTAssertLessThan(deepest, 0.15)
    }

    func testHeldUpItHangsInTheAirAndFallsWhenLetGo() {
        var body = SlimeBody()
        let rest = size(body)
        body.hold(at: CGPoint(x: 0.5, y: 0.62))
        run(&body, 1.2)
        XCTAssertTrue(body.isHeld)
        XCTAssertGreaterThan(body.heightOffGround, 0.02, "its base leaves the ground")
        XCTAssertGreaterThan(size(body).height, rest.height * 1.05, "it hangs, stretched")

        body.release()
        var wasAirborne = false
        run(&body, 3) { if $0.isAirborne { wasAirborne = true } }
        XCTAssertTrue(wasAirborne)
        XCTAssertFalse(body.isAirborne)
        XCTAssertFalse(body.isActive, "it settles back into its shape")
    }

    func testLandingIsReported() {
        var body = SlimeBody()
        body.hold(at: CGPoint(x: 0.5, y: 0.62))
        run(&body, 1)
        body.release()
        var landings = 0
        var time = 0.0
        while time < 2 {
            body.advance(by: 1.0 / 60, windowVelocity: .zero, bodySize: frame)
            if body.takeLanding() { landings += 1 }
            time += 1.0 / 60
        }
        XCTAssertEqual(landings, 1)
    }

    func testShakenWhileHeldItSwingsButStaysInItsWindow() {
        var body = SlimeBody()
        body.hold(at: CGPoint(x: 0.5, y: 0.62))
        var time = 0.0, x = 0.0, widest = 0.0
        while time < 2 {
            let next = sin(time * 5 * .pi) * 55
            body.advance(by: 1.0 / 120, windowVelocity: CGVector(dx: (next - x) * 120, dy: 0), bodySize: frame)
            x = next
            widest = max(widest, Double(body.largestOffset))
            let warp = body.warpGeometry()
            for index in 0..<warp.vertexCount {
                let point = warp.destPosition(at: index)
                XCTAssert((-0.001...1.001).contains(point.x) && (-0.001...1.001).contains(point.y), "out of its window: \(point)")
            }
            time += 1.0 / 120
        }
        XCTAssertGreaterThan(widest, 0.05, "it swings")
        XCTAssertEqual(body.takeDrift(), 0, "and does not move along by itself while held")
    }

    func testAHopGoesRoughlyAsFarAsAsked() {
        for asked in [0.2, 0.45] {
            var body = SlimeBody()
            XCTAssertTrue(body.canHop)
            body.startHop(dx: asked, height: 0.14)
            var wasAirborne = false
            let drift = run(&body, 2) { if $0.isAirborne { wasAirborne = true } }
            XCTAssertTrue(wasAirborne, "it leaves the ground")
            XCTAssertEqual(drift, asked, accuracy: asked * 0.35)
            XCTAssertTrue(body.canHop, "and can hop again once it has landed")
        }
    }

    func testCannotHopWhileHeld() {
        var body = SlimeBody()
        body.hold(at: CGPoint(x: 0.5, y: 0.6))
        XCTAssertFalse(body.canHop)
    }

    func testThrownItTravelsAndStops() {
        var body = SlimeBody()
        body.hold(at: CGPoint(x: 0.5, y: 0.62))
        run(&body, 0.5)
        body.release(velocity: SIMD2(-8, 0))
        let drift = run(&body, 4)
        XCTAssertLessThan(drift, -1, "it goes the way it was thrown")
        XCTAssertGreaterThan(drift, -8)
        XCTAssertFalse(body.isActive)
    }

    func testMusclesBendTheBodyAndLetGoAgain() {
        var body = SlimeBody()
        let rest = size(body)
        body.muscle = SlimeBody.Muscle(widen: 0.9, stretch: 1.13, lean: 0)
        run(&body, 1)
        XCTAssertGreaterThan(size(body).height, rest.height * 1.06)
        body.muscle = SlimeBody.Muscle()
        run(&body, 3)
        XCTAssertFalse(body.isActive)
    }

    /// Frames that do not divide into whole steps once blew it up: the sliver of a step left over
    /// turned the constraints' corrections into huge speeds.
    func testUnevenFramesDoNotBlowItUp() {
        var body = SlimeBody()
        body.configure(body: CGRect(x: 0.1833, y: 0.164, width: 0.6333, height: 0.5148), frame: frame)
        var largest: CGFloat = 0
        for frameNumber in 0..<240 {
            if frameNumber % 18 == 0 { body.poke(at: CGPoint(x: 0.5, y: 0.39), strength: 4) }
            body.muscle = SlimeBody.Muscle(widen: 0.99, stretch: 1.015, lean: 0)
            body.advance(by: 0.0163 + Double(frameNumber % 5) * 0.0003, windowVelocity: .zero, bodySize: frame)
            _ = body.takeDrift()
            largest = max(largest, body.largestOffset)
        }
        XCTAssertLessThan(largest, 0.12)
    }

    func testWarpCoversTheWholeFrameAndIsPlainAtRest() {
        let body = SlimeBody()
        let warp = body.warpGeometry()
        XCTAssertEqual(warp.numberOfColumns, body.columns)
        XCTAssertEqual(warp.numberOfRows, body.rows)
        for index in 0..<warp.vertexCount {
            XCTAssertEqual(warp.sourcePosition(at: index), warp.destPosition(at: index))
        }
    }
}
