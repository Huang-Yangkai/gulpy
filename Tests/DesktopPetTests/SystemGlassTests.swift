import AppKit
import SwiftUI
import XCTest
@testable import DesktopPet

final class BodyOutlinesTests: XCTestCase {
    /// A sheet of two frames, 128 by 128 points each, on clear ground: a circle of radius 32 about
    /// the middle of the first, and nothing in the second. It is drawn at its own size, with no
    /// scaling in between to make it lopsided.
    private func sheet() -> NSImage {
        NSImage(size: NSSize(width: 256, height: 128), flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 32, y: 32, width: 64, height: 64)).fill()
            return true
        }
    }

    private func outlines() throws -> BodyOutlines {
        try XCTUnwrap(BodyOutlines(drawing: sheet(), grid: PetGrid(columns: 2, rows: 1)))
    }

    private func distanceFromMiddle(_ point: CGPoint) -> CGFloat {
        hypot(point.x - 0.5, point.y - 0.5)
    }

    func testTheOutlineRunsRoundTheEdgeOfWhatIsDrawn() throws {
        let points = try outlines().frames[0]
        XCTAssertEqual(points.count, BodyOutlines.points)
        for point in points {
            // Half a pixel of the 128 the frame is looked at in, with a little to spare.
            XCTAssertEqual(distanceFromMiddle(point), 0.25, accuracy: 0.01, "\(point)")
        }
    }

    func testItStartsUnderTheMiddleOfTheBodyAndGoesUpItsLeftSide() throws {
        let points = try outlines().frames[0]
        XCTAssertEqual(points[0].x, 0.5, accuracy: 0.02)
        XCTAssertEqual(points[0].y, 0.25, accuracy: 0.01, "on the underside")
        XCTAssertLessThan(points[2].x, points[0].x, "to the left of where it started")
        XCTAssertGreaterThan(points[2].y, points[0].y, "and on up the side, not down below it")
        XCTAssertGreaterThan(points[BodyOutlines.points / 4].y, 0.5, "a quarter round is up the left side")
    }

    func testWhatIsRoundShapedComesOutRoundOnBothSides() throws {
        let points = try outlines().frames[0]
        for (index, point) in points.enumerated() {
            let across = points[(BodyOutlines.points - index) % BodyOutlines.points]
            XCTAssertEqual(point.x + across.x, 1, accuracy: 0.01, "point \(index)")
            XCTAssertEqual(point.y, across.y, accuracy: 0.01, "point \(index)")
        }
    }

    func testAFrameWithNothingInItHasNoOutline() throws {
        XCTAssertTrue(try outlines().frames[1].isEmpty)
    }

    func testTheInsideLineIsDrawnInFromTheRim() throws {
        let outside = try outlines().frames[0]
        let inside = BodyOutlines.inside(outside, by: 0.05)
        XCTAssertEqual(inside.count, outside.count)
        for (outer, inner) in zip(outside, inside) {
            XCTAssertEqual(distanceFromMiddle(inner), 0.20, accuracy: 0.01, "\(inner)")
            XCTAssertLessThan(distanceFromMiddle(inner), distanceFromMiddle(outer))
        }
    }

    func testTheInsideLineStopsShortOfSwallowingASmallBody() throws {
        // Asked to draw further in than the body is wide, nothing goes past the middle.
        for inner in BodyOutlines.inside(try outlines().frames[0], by: 2) {
            XCTAssertEqual(distanceFromMiddle(inner), 0, accuracy: 0.0001)
        }
    }

    // MARK: - The soft body

    private func grid(columns: Int, rows: Int, _ place: (CGPoint) -> CGPoint) -> [SIMD4<Float>] {
        var grid: [SIMD4<Float>] = []
        for row in 0...rows {
            for column in 0...columns {
                let rest = CGPoint(x: CGFloat(column) / CGFloat(columns), y: CGFloat(row) / CGFloat(rows))
                let drawn = place(rest)
                grid.append(SIMD4(Float(drawn.x), Float(drawn.y), Float(rest.x), Float(rest.y)))
            }
        }
        return grid
    }

    private let points = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.5, y: 0.9), CGPoint(x: 0.83, y: 0.37)]

    func testABodyAtRestLeavesEveryPointWhereItIs() {
        let atRest = grid(columns: 2, rows: 2) { $0 }
        for point in points {
            let moved = BodyOutlines.moved(point, through: atRest, columns: 2, rows: 2)
            XCTAssertEqual(moved.x, point.x, accuracy: 0.0001)
            XCTAssertEqual(moved.y, point.y, accuracy: 0.0001)
        }
    }

    func testABodyMovedCarriesItsPointsWithIt() {
        let moved = grid(columns: 3, rows: 3) { CGPoint(x: $0.x + 0.1, y: $0.y - 0.2) }
        for point in points {
            let drawn = BodyOutlines.moved(point, through: moved, columns: 3, rows: 3)
            XCTAssertEqual(drawn.x, point.x + 0.1, accuracy: 0.0001)
            XCTAssertEqual(drawn.y, point.y - 0.2, accuracy: 0.0001)
        }
    }

    func testABodyStretchedWiderDrawsItsPointsWider() {
        let stretched = grid(columns: 2, rows: 2) { CGPoint(x: $0.x * 2, y: $0.y) }
        for point in points {
            let drawn = BodyOutlines.moved(point, through: stretched, columns: 2, rows: 2)
            XCTAssertEqual(drawn.x, point.x * 2, accuracy: 0.0001)
            XCTAssertEqual(drawn.y, point.y, accuracy: 0.0001)
        }
    }

    func testAGridThatIsNotTheBodysOwnChangesNothing() {
        for point in points {
            let drawn = BodyOutlines.moved(point, through: [SIMD4<Float>.zero], columns: 2, rows: 2)
            XCTAssertEqual(drawn, point)
        }
    }
}

final class BodyOutlineInSceneTests: XCTestCase {
    @MainActor
    private func scene() throws -> (PetScene, PetRect) {
        let scene = PetScene(size: CGSize(width: 210, height: 230))
        try scene.apply(character: try XCTUnwrap(CharacterStore().active))
        scene.setRefracting(true)
        return (scene, try XCTUnwrap(scene.currentCharacter?.manifest.body))
    }

    @MainActor
    func testTheOutlineFollowsTheBodyInItsFrame() throws {
        let (scene, body) = try scene()
        let outline = try XCTUnwrap(scene.bodyOutline())
        XCTAssertEqual(outline.points.count, BodyOutlines.points)
        XCTAssertTrue(outline.inner.isEmpty, "no rim was asked for")
        let xs = outline.points.map(\.x), ys = outline.points.map(\.y)
        let frame = CGRect(x: body.x, y: body.y, width: body.width, height: body.height)
        // The line is taken where the body is half covered, a hair inside where it is drawn.
        XCTAssertEqual(try XCTUnwrap(xs.min()), frame.minX, accuracy: 0.015)
        XCTAssertEqual(try XCTUnwrap(xs.max()), frame.maxX, accuracy: 0.015)
        XCTAssertEqual(try XCTUnwrap(ys.min()), frame.minY, accuracy: 0.015)
        XCTAssertEqual(try XCTUnwrap(ys.max()), frame.maxY, accuracy: 0.015)
        XCTAssertEqual(outline.points[0].x, frame.midX, accuracy: 0.02, "from the middle of the underside")
        XCTAssertEqual(outline.points[0].y, frame.minY, accuracy: 0.015)
    }

    @MainActor
    func testAPetAtRestIsDrawnJustWhereItsGlassIsLaidOut() throws {
        // Nothing may come between the two while the pet stands still, or the glass would not fit it.
        let (scene, _) = try scene()
        let outline = try XCTUnwrap(scene.bodyOutline())
        for point in [CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.65)] {
            let drawn = outline.now.scenePoint(point), laidOut = outline.rest.scenePoint(point)
            XCTAssertEqual(drawn.x, laidOut.x, accuracy: 0.5, "\(point)")
            XCTAssertEqual(drawn.y, laidOut.y, accuracy: 0.5, "\(point)")
        }
    }

    @MainActor
    func testARimIsDrawnInsideTheOutline() throws {
        let (scene, body) = try scene()
        let rim = try XCTUnwrap(scene.bodyOutline(rim: 0.2))
        XCTAssertEqual(rim.inner.count, rim.points.count)
        let middle = CGPoint(x: body.x + body.width / 2, y: body.y + body.height / 2)
        for (outer, inner) in zip(rim.points, rim.inner) {
            XCTAssertGreaterThan(hypot(outer.x - middle.x, outer.y - middle.y), hypot(inner.x - middle.x, inner.y - middle.y))
        }
        // A fifth of the frame's height, from the middle of the underside straight up.
        let frame = try XCTUnwrap(scene.bodyOutline()).rest
        XCTAssertEqual(rim.inner[0].y - rim.points[0].y, 0.2 * frame.yAxis.y / frame.xAxis.x, accuracy: 0.003)
        XCTAssertEqual(rim.inner[0].x, rim.points[0].x, accuracy: 0.003)
    }

    @MainActor
    func testAnotherFrameHasAnotherOutline() throws {
        let (scene, _) = try scene()
        let idle = try XCTUnwrap(scene.bodyOutline()).points
        scene.setState(.walkLeft)
        let walking = try XCTUnwrap(scene.bodyOutline()).points
        XCTAssertNotEqual(idle, walking)
        XCTAssertEqual(walking.count, idle.count, "and as many points, each where the other frame's is")
    }

    @MainActor
    func testAPetDrawnPlainHasNoOutlineForGlass() throws {
        let scene = PetScene(size: CGSize(width: 210, height: 230))
        try scene.apply(character: try XCTUnwrap(CharacterStore().active))
        XCTAssertNil(scene.bodyOutline())
    }
}

final class GlassPlacementTests: XCTestCase {
    // A frame 200 by 180 points, its bottom-left corner 20 points in and 10 up, in a window 230 high.
    private let rest = PetScene.OutlinePlacement(origin: CGPoint(x: 20, y: 10), xAxis: CGPoint(x: 200, y: 0), yAxis: CGPoint(x: 0, y: 180))
    private let height: CGFloat = 230

    private func placement(now: PetScene.OutlinePlacement) -> CGAffineTransform {
        PetWindowController.placement(of: PetScene.BodyOutline(points: [], inner: [], now: now, rest: rest), height: height)
    }

    /// A point of the frame, as the glass has it laid out: at rest and counted from the top.
    private func laidOut(_ point: CGPoint) -> CGPoint {
        let at = rest.scenePoint(point)
        return CGPoint(x: at.x, y: height - at.y)
    }

    private func check(_ transform: CGAffineTransform, takes point: CGPoint, to expected: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        let result = laidOut(point).applying(transform)
        XCTAssertEqual(result.x, expected.x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(result.y, expected.y, accuracy: 0.001, file: file, line: line)
    }

    func testAPetAtRestLeavesItsGlassWhereItIsLaidOut() {
        let transform = placement(now: rest)
        for point in [CGPoint(x: 0.5, y: 0), CGPoint(x: 0, y: 0.2), CGPoint(x: 1, y: 1), CGPoint(x: 0.7, y: 0.55)] {
            check(transform, takes: point, to: laidOut(point))
        }
    }

    func testAPetLiftedOffTheGroundLiftsItsGlass() {
        // Nine points up in the scene are nine points up in the glass, which counts from the top.
        let lifted = PetScene.OutlinePlacement(origin: CGPoint(x: 20, y: 19), xAxis: rest.xAxis, yAxis: rest.yAxis)
        let transform = placement(now: lifted)
        XCTAssertEqual(transform.tx, 0, accuracy: 0.001)
        XCTAssertEqual(transform.ty, -9, accuracy: 0.001)
        for point in [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.5, y: 0.7)] {
            let whereItWas = laidOut(point)
            check(transform, takes: point, to: CGPoint(x: whereItWas.x, y: whereItWas.y - 9))
        }
    }

    func testASmallerPetShrinksItsGlassAboutWhereItStands() {
        // The sprite stands on the middle of its underside, and grows and shrinks from there.
        let stand = CGPoint(x: 0.5, y: 0)
        let standing = rest.scenePoint(stand)
        let smaller = PetScene.OutlinePlacement(
            origin: CGPoint(x: standing.x + (rest.origin.x - standing.x) * 0.9, y: standing.y + (rest.origin.y - standing.y) * 0.9),
            xAxis: CGPoint(x: 180, y: 0), yAxis: CGPoint(x: 0, y: 162)
        )
        let transform = placement(now: smaller)
        check(transform, takes: stand, to: laidOut(stand))
        check(transform, takes: CGPoint(x: 1, y: 0), to: laidOut(CGPoint(x: 0.5 + 0.5 * 0.9, y: 0)))
        check(transform, takes: CGPoint(x: 0.5, y: 1), to: laidOut(CGPoint(x: 0.5, y: 0.9)))
    }

    func testAPetThatBreathesNarrowerAndTallerTakesItsGlassWithIt() {
        // Narrower by 1.2 % and taller by 1.8 %, about the point the sprite stands on.
        let standing = rest.scenePoint(CGPoint(x: 0.5, y: 0))
        let breathing = PetScene.OutlinePlacement(
            origin: CGPoint(x: standing.x + (rest.origin.x - standing.x) * 0.988, y: standing.y),
            xAxis: CGPoint(x: 200 * 0.988, y: 0), yAxis: CGPoint(x: 0, y: 180 * 1.018)
        )
        let transform = placement(now: breathing)
        check(transform, takes: CGPoint(x: 0.5, y: 0), to: laidOut(CGPoint(x: 0.5, y: 0)))
        check(transform, takes: CGPoint(x: 0.5, y: 1), to: CGPoint(x: 120, y: height - (standing.y + 180 * 1.018)))
        let low = laidOut(CGPoint(x: 0, y: 0.2))
        check(transform, takes: CGPoint(x: 0, y: 0.2), to: CGPoint(x: low.x + 100 * 0.012, y: low.y - 36 * 0.018))
    }

    func testAPetLeaningOverLeansItsGlassTheSameWay() {
        // A quarter turn against the clock, about the point it stands on: what was to the right is now above.
        let standing = rest.scenePoint(CGPoint(x: 0.5, y: 0))
        func turned(_ point: CGPoint) -> CGPoint {
            CGPoint(x: standing.x - (point.y - standing.y), y: standing.y + (point.x - standing.x))
        }
        let leaning = PetScene.OutlinePlacement(origin: turned(rest.origin), xAxis: CGPoint(x: 0, y: 200), yAxis: CGPoint(x: -180, y: 0))
        let transform = placement(now: leaning)
        check(transform, takes: CGPoint(x: 1, y: 0), to: CGPoint(x: standing.x, y: height - (standing.y + 100)))
    }
}

final class SystemGlassTests: XCTestCase {
    @MainActor
    private func makeController() throws -> PetWindowController {
        let controller = try PetWindowController(character: try XCTUnwrap(CharacterStore().active),
                                                 preferences: PetPreferences(defaults: MemoryDefaults()))
        controller.screenCaptureAllowed = { false }
        addTeardownBlock { @MainActor in controller.hide() }
        return controller
    }

    @MainActor
    private func settle(_ seconds: TimeInterval) {
        let waited = expectation(description: "a moment")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
        wait(for: [waited], timeout: seconds + 2)
    }

    @MainActor
    func testTheSystemsGlassAsksForNoPermissionAndReadsNothingFromTheScreen() throws {
        guard SystemGlass.isSupported else { throw XCTSkip("this system has no Liquid Glass of its own") }
        let controller = try makeController()
        controller.requestScreenCapture = { XCTFail("the system's glass takes in what is behind it by itself") }
        controller.makeScreenSource = { device in
            XCTFail("the system's glass reads nothing from the screen")
            return PatternBackdropSource(device: device)
        }
        controller.setGlassStyle(.system)
        controller.show()
        controller.tryRefraction()
        XCTAssertTrue(controller.isRefracting, "the body is glass")
        XCTAssertFalse(controller.hasBackdrop, "over no picture of the screen")
        settle(0.3)
        XCTAssertFalse(controller.hasBackdrop)
    }

    @MainActor
    func testTheShapeOfTheGlassIsNotMadeANewEveryFrameWhileThePetOnlyBreathes() throws {
        guard SystemGlass.isSupported else { throw XCTSkip("this system has no Liquid Glass of its own") }
        let controller = try makeController()
        controller.preferences.roamingEnabled = false
        controller.setGlassStyle(.system)
        controller.show()
        controller.tryRefraction()
        controller.scene.settleBody()
        // The first shape is the glass's own; after that the breathing, the blinking and the face
        // moving about must not count: each new shape has the system work the glass out again.
        let before = controller.systemGlassShapeChanges
        settle(0.8)
        XCTAssertLessThanOrEqual(controller.systemGlassShapeChanges - before, 1, "a quarter of a second of frames went by")
    }

    @MainActor
    func testBackFromTheSystemsGlassTheLensIsWhatIsDrawn() throws {
        guard SystemGlass.isSupported else { throw XCTSkip("this system has no Liquid Glass of its own") }
        let controller = try makeController()
        controller.screenCaptureAllowed = { true }
        var sources = 0
        controller.makeScreenSource = { device in
            sources += 1
            return PatternBackdropSource(device: device)
        }
        controller.setGlassStyle(.system)
        controller.show()
        controller.tryRefraction()
        XCTAssertFalse(controller.hasBackdrop)

        controller.setGlassStyle(.lens)
        XCTAssertTrue(controller.isRefracting)
        XCTAssertEqual(sources, 1, "the lens is given its picture of the screen again")
    }

    @MainActor
    func testOutOfSightTheGlassIsLeftAloneUntilThePetIsShownAgain() throws {
        guard SystemGlass.isSupported else { throw XCTSkip("this system has no Liquid Glass of its own") }
        let controller = try makeController()
        controller.setGlassStyle(.system)
        controller.show()
        controller.tryRefraction()
        XCTAssertTrue(controller.isRefracting)
        // Out of sight nothing is drawn, so the glass is no longer given shapes, as the lens is no
        // longer given pictures; and it is gone back to when the pet is shown again.
        let changes = controller.systemGlassShapeChanges
        controller.hide()
        settle(0.3)
        XCTAssertEqual(controller.systemGlassShapeChanges, changes)
        controller.preferences.bodyColorHex = "#FF8800"
        controller.show()
        XCTAssertGreaterThan(controller.systemGlassShapeChanges, changes, "shown again, the glass follows the body's new colour")
        controller.preferences.bodyColorHex = nil
    }
}
