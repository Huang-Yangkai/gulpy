import AppKit
import XCTest
@testable import DesktopPet

final class GroundTests: XCTestCase {
    @MainActor
    private func makePet(fixed: Bool = true, height: Double = 0) throws -> (PetWindowController, CGRect) {
        let before = PetScene.defaultUsesSlime
        PetScene.defaultUsesSlime = true
        // Put back afterwards, or the classes that run on after this one get slime too.
        addTeardownBlock { @MainActor in PetScene.defaultUsesSlime = before }
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.climbs = false
        preferences.roamingEnabled = false
        preferences.groundIsFixed = fixed
        preferences.groundHeight = height
        let pet = try PetWindowController(character: try XCTUnwrap(CharacterStore().active), preferences: preferences)
        pet.screenCaptureAllowed = { true }
        pet.requestScreenCapture = { XCTFail("a test must not put up the system's prompt") }
        pet.show()
        let visible = try XCTUnwrap(pet.visibleFrame)
        pet.moveHome(to: CGPoint(x: visible.midX, y: visible.minY + 300))
        addTeardownBlock { @MainActor in pet.dismiss() }
        return (pet, visible)
    }

    @MainActor
    private func wait(_ seconds: TimeInterval, until met: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !met(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    @MainActor
    private func carry(_ pet: PetWindowController, to origin: CGPoint) {
        pet.spriteView.onDragBegan?(CGPoint(x: 100, y: 60))
        pet.window.setFrameOrigin(origin)
        wait(0.5)
        pet.spriteView.onDragEnded?()
    }

    @MainActor
    func testLetGoInMidAirItFallsToTheGround() throws {
        let (pet, visible) = try makePet()
        XCTAssertEqual(pet.bodyFrame.minY, visible.minY, accuracy: 1, "put anywhere, it stands on it")
        carry(pet, to: CGPoint(x: visible.minX + 200, y: visible.minY + 400))
        XCTAssertGreaterThan(pet.bodyFrame.minY, visible.minY + 200)
        XCTAssertEqual(pet.climber.landing?.minY ?? 0, visible.minY, accuracy: 1)
        wait(6) { !pet.climber.isInTheAir }
        XCTAssertEqual(pet.bodyFrame.minY, visible.minY, accuracy: 1)
        XCTAssertEqual(pet.home.y, pet.window.frame.minY, accuracy: 1)
        wait(5) { pet.isIdle }
        XCTAssertTrue(pet.isIdle, "and then goes on as before")
    }

    @MainActor
    func testCaughtInMidAirItStaysInTheHand() throws {
        let (pet, visible) = try makePet()
        carry(pet, to: CGPoint(x: visible.minX + 200, y: visible.minY + 500))
        pet.spriteView.onDragBegan?(CGPoint(x: 100, y: 60))
        XCTAssertFalse(pet.climber.isInTheAir)
        let height = pet.window.frame.minY
        wait(0.5)
        XCTAssertEqual(pet.window.frame.minY, height, accuracy: 1)
    }

    @MainActor
    func testTheGroundCanBeMovedAndTheyStandOnIt() throws {
        let (pet, visible) = try makePet()
        pet.preferences.groundHeight = 0.4
        XCTAssertEqual(pet.bodyFrame.minY, visible.minY + visible.height * 0.4, accuracy: 1.5)
        carry(pet, to: CGPoint(x: visible.minX + 200, y: visible.minY + 10))
        wait(5) { !pet.climber.isInTheAir && pet.isIdle }
        XCTAssertEqual(pet.bodyFrame.minY, visible.minY + visible.height * 0.4, accuracy: 1.5, "from below it gets up on it")
    }

    @MainActor
    func testWithoutItTheGroundIsWhereverItIsPutUntilItIsSwitchedOn() throws {
        let (pet, visible) = try makePet(fixed: false)
        carry(pet, to: CGPoint(x: visible.minX + 200, y: visible.minY + 400))
        wait(1)
        XCTAssertEqual(pet.window.frame.minY, visible.minY + 400, accuracy: 1)
        pet.preferences.groundIsFixed = true
        XCTAssertTrue(pet.climber.isInTheAir)
        wait(6) { !pet.climber.isInTheAir }
        XCTAssertEqual(pet.bodyFrame.minY, visible.minY, accuracy: 1)
    }

    /// How many body heights it goes when it is thrown.
    @MainActor
    private func glide(_ friction: Double) -> Double {
        var body = SlimeBody()
        body.glideFriction = SlimeBody.friction(for: friction)
        body.release(velocity: SIMD2(5, 0))
        var way = 0.0
        for _ in 0..<300 {
            body.advance(by: 1.0 / 60, windowVelocity: nil, bodySize: CGSize(width: 200, height: 150))
            way += body.takeDrift()
        }
        return way
    }

    @MainActor
    func testTheMoreSlipperyTheFurtherItSlides() {
        let ways = [0, 0.4, PetPreferences.usualFriction, 1].map(glide)
        XCTAssertEqual(ways, ways.sorted(by: >))
        XCTAssertGreaterThan(ways[0], ways[2] * 4)
        XCTAssertEqual(SlimeBody.friction(for: PetPreferences.usualFriction), SlimeBody().friction, accuracy: 0.5, "as it always was")
    }

    func testItsOwnHopsGoAsFarHoweverSlipperyItIs() {
        let ways = [0, 1].map { share -> Double in
            var body = SlimeBody()
            body.glideFriction = SlimeBody.friction(for: share)
            body.startHop(dx: 0.3, height: 0.14)
            var way = 0.0
            for _ in 0..<180 {
                body.advance(by: 1.0 / 60, windowVelocity: nil, bodySize: CGSize(width: 200, height: 150))
                way += body.takeDrift()
            }
            return way
        }
        XCTAssertEqual(ways[0], ways[1], accuracy: 0.001)
    }
}
