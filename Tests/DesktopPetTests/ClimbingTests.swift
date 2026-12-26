import AppKit
import XCTest
@testable import DesktopPet

final class ClimbingTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 60, width: 1440, height: 800), body = CGSize(width: 100, height: 80)
    private func window(_ id: CGWindowID, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, layer: Int = 0, alpha: CGFloat = 1) -> ScreenWindow {
        ScreenWindow(id: id, frame: CGRect(x: x, y: y, width: width, height: height), layer: layer, alpha: alpha)
    }
    private func ledges(_ windows: [ScreenWindow]) -> [Ledge] { Ledge.all(among: windows, in: screen, for: body) }

    func testALedgeIsWhatCanBeSeenOfAWindowsTopEdge() {
        XCTAssertEqual(ledges([window(1, 200, 200, 600, 300)]).map(\.range), [208...792])
        XCTAssertEqual(ledges([window(1, 0, 60, 1440, 800)]), [], "no room above one that fills the screen")
        XCTAssertEqual(ledges([window(1, 200, 200, 120, 300)]), [], "too narrow")
        XCTAssertEqual(ledges([window(1, 200, 200, 600, 300, layer: 25), window(2, 200, 200, 600, 300, alpha: 0)]), [], "no ordinary windows")
        // One in front takes away what it covers of the edge; one behind, or one below the edge, nothing.
        let covered = ledges([window(2, 400, 400, 200, 300), window(1, 200, 200, 600, 300)])
        XCTAssertEqual(covered.filter { $0.window == 1 }.map(\.range), [208...400, 600...792])
        XCTAssertEqual(ledges([window(1, 200, 200, 600, 300), window(2, 400, 450, 200, 100)]).filter { $0.window == 1 }.map(\.range), [208...792])
        XCTAssertEqual(ledges([window(2, 400, 210, 200, 200), window(1, 200, 200, 600, 300)]).filter { $0.window == 1 }.map(\.range), [208...792])
    }

    private final class Desk: @unchecked Sendable { var windows: [ScreenWindow] = [] }

    @MainActor
    private func makePet() throws -> (PetWindowController, Desk, CGRect) {
        let before = PetScene.defaultUsesSlime
        PetScene.defaultUsesSlime = true
        // Put back afterwards, or the classes that run on after this one get slime too.
        addTeardownBlock { @MainActor in PetScene.defaultUsesSlime = before }
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.soundEnabled = false
        let pet = try PetWindowController(character: try XCTUnwrap(CharacterStore().active), preferences: preferences)
        pet.screenCaptureAllowed = { true }
        let desk = Desk()
        pet.climber.lookout.windows = { _ in desk.windows }
        pet.show()
        let visible = try XCTUnwrap(pet.visibleFrame)
        pet.moveHome(to: CGPoint(x: visible.minX + 300, y: visible.minY))
        preferences.roamingEnabled = false
        addTeardownBlock { @MainActor in pet.dismiss() }
        return (pet, desk, visible)
    }

    @MainActor
    private func wait(_ seconds: TimeInterval, until met: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !met(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Up onto a window 250 points over the ground, 600 wide.
    @MainActor
    private func climbed() throws -> (PetWindowController, Desk, CGRect) {
        let (pet, desk, visible) = try makePet()
        desk.windows = [window(7, visible.minX + 150, visible.minY + 50, 600, 250)]
        var started: Bool?
        pet.climber.climb(within: 400) { started = $0 }
        wait(5) { started != nil && !pet.climber.isInTheAir }
        XCTAssertEqual(started, true)
        XCTAssertEqual(pet.climber.perch?.window, 7)
        XCTAssertEqual(pet.bodyFrame.minY, desk.windows[0].frame.maxY, accuracy: 1.5, "its feet on the edge")
        return (pet, desk, visible)
    }

    @MainActor
    func testItSitsOnAWindowAndGoesAlongWithIt() throws {
        let (pet, desk, _) = try climbed()
        let home = pet.home, before = pet.window.frame.origin
        desk.windows[0] = window(7, desk.windows[0].frame.minX + 90, desk.windows[0].frame.minY + 40, 600, 250)
        wait(3) { abs(pet.window.frame.minX - before.x - 90) < 1.5 }
        XCTAssertEqual(pet.window.frame.minX, before.x + 90, accuracy: 1.5)
        XCTAssertEqual(pet.window.frame.minY, before.y + 40, accuracy: 1.5)
        XCTAssertEqual(pet.home, home, "it still lives on the ground")
        let range = try XCTUnwrap(pet.groundRange)
        XCTAssertLessThan(range.1 - range.0, 600, "up there it can only go as far as the edge does")
    }

    /// Others have to know where it is going to, not only where it is, or two land on one spot.
    @MainActor
    func testWhereItWillLandIsKnownWhileItIsInTheAir() throws {
        let (pet, desk, visible) = try makePet()
        XCTAssertNil(pet.climber.landing)
        desk.windows = [window(7, visible.minX + 150, visible.minY + 50, 600, 250)]
        pet.climber.climb(within: 400) { _ in }
        wait(5) { pet.climber.landing != nil }
        let landing = try XCTUnwrap(pet.climber.landing)
        wait(5) { !pet.climber.isInTheAir }
        XCTAssertEqual(landing.midX, pet.bodyFrame.midX, accuracy: 2)
        XCTAssertEqual(landing.minY, desk.windows[0].frame.maxY, accuracy: 2)
    }

    @MainActor
    func testItFallsWhenTheWindowIsGone() throws {
        let (pet, desk, _) = try climbed()
        var fell = false
        pet.climber.onFall = { fell = true }
        desk.windows = []
        wait(4) { fell && !pet.climber.isInTheAir }
        XCTAssertTrue(fell)
        XCTAssertNil(pet.climber.perch)
        XCTAssertEqual(pet.window.frame.minY, pet.home.y, accuracy: 1.5)
        wait(3) { pet.isIdle }
        XCTAssertTrue(pet.isIdle, "and then goes on as before")
    }

    @MainActor
    func testItGetsDownWhenItIsNotToClimbOrIsPutAway() throws {
        let (pet, _, _) = try climbed()
        pet.preferences.climbs = false
        wait(4) { !pet.climber.isInTheAir }
        XCTAssertEqual(pet.window.frame.minY, pet.home.y, accuracy: 1.5)

        let (other, _, _) = try climbed()
        other.hide()
        XCTAssertNil(other.climber.perch)
        XCTAssertEqual(other.window.frame.origin, other.home)
    }

    @MainActor
    func testSetDownOnAnEdgeItTakesHold() throws {
        let (pet, desk, visible) = try makePet()
        desk.windows = [window(7, visible.minX + 150, visible.minY + 50, 600, 250)]
        let home = pet.home, edge = desk.windows[0].frame.maxY
        pet.spriteView.onDragBegan?(CGPoint(x: 100, y: 60))
        pet.window.setFrameOrigin(CGPoint(x: visible.minX + 350, y: pet.originY(standingAt: edge + 12)))
        pet.spriteView.onDragEnded?()
        wait(3) { pet.climber.perch != nil }
        XCTAssertEqual(pet.climber.perch?.window, 7)
        XCTAssertEqual(pet.bodyFrame.minY, edge, accuracy: 1.5)
        XCTAssertEqual(pet.home, home)

        pet.spriteView.onDragBegan?(CGPoint(x: 100, y: 60))
        XCTAssertNil(pet.climber.perch, "picked up, it lets go")
        pet.window.setFrameOrigin(CGPoint(x: visible.minX + 350, y: visible.minY + 100))
        pet.spriteView.onDragEnded?()
        wait(0.6) { false }
        XCTAssertNil(pet.climber.perch)
    }
}
