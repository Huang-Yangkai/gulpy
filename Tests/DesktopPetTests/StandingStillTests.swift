import AppKit
import SpriteKit
import XCTest
@testable import DesktopPet

/// Standing still, a pet only draws the frames that can be told from the one before.
@MainActor
final class StandingStillTests: XCTestCase {
    private var time: TimeInterval = 1000

    private func makePet(scale: Double = 0.5) throws -> PetWindowController {
        let before = PetScene.defaultUsesSlime
        PetScene.defaultUsesSlime = true
        // Put back afterwards, or the classes that run on after this one get slime too.
        addTeardownBlock { @MainActor in PetScene.defaultUsesSlime = before }
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.soundEnabled = false
        preferences.roamingEnabled = false
        preferences.refractionEnabled = false
        preferences.scale = scale
        let pet = try PetWindowController(character: try XCTUnwrap(CharacterStore().active), preferences: preferences)
        pet.show()
        // Frames only come from here.
        pet.spriteView.isPaused = true
        pet.scene.clock = { [unowned self] in time }
        addTeardownBlock { @MainActor in pet.dismiss() }
        return pet
    }

    /// Goes on for a while, thirty times a second; returns how many frames were asked for and drawn.
    @discardableResult
    private func run(_ pet: PetWindowController, _ seconds: TimeInterval) -> (asked: Int, drawn: Int) {
        var drawn = 0
        let asked = Int(seconds * 30)
        for _ in 0..<asked {
            time += 1.0 / 30
            guard pet.view(pet.spriteView, shouldRenderAtTime: time) else { continue }
            pet.scene.update(time)
            drawn += 1
        }
        return (asked, drawn)
    }

    /// Goes on until it stands still between two frames.
    private func rest(_ pet: PetWindowController) {
        for _ in 0..<600 {
            run(pet, 1.0 / 30)
            if pet.scene.canWait() { return }
        }
        XCTFail("it never came to rest")
    }

    func testMostFramesOfOneThatStandsStillAreLeftOut() throws {
        let pet = try makePet()
        run(pet, 2)
        let (asked, drawn) = run(pet, 20)
        XCTAssertLessThan(drawn, asked * 2 / 3)
        XCTAssertGreaterThan(drawn, asked / 5, "but it is looked at ten times a second in any case")
    }

    func testWhateverHappensIsDrawnAtOnce() throws {
        let pet = try makePet()
        func check(_ what: String, _ happens: () -> Void) {
            rest(pet)
            happens()
            XCTAssertFalse(pet.scene.canWait(), what)
        }
        check("poked") { pet.scene.playWobble() }
        check("hearts") { pet.scene.emit("heart.fill", color: .red) }
        run(pet, 0.1)
        pet.scene.children.filter { $0.zPosition == 10 }.forEach { $0.removeFromParent() }
        check("a new look") { pet.scene.setState(.happy) }
        pet.scene.setState(.idle)
        check("a file on the pointer") { pet.scene.watchesPointer = true }
        pet.scene.watchesPointer = false
        check("picked up") { pet.scene.startCarry(at: CGPoint(x: 50, y: 50)) }
    }

    func testWithTheScreenBehindItShownEveryFrameIsDrawn() throws {
        let pet = try makePet()
        rest(pet)
        pet.scene.onFrame = { pet.scene.drawsEveryFrame = true }
        time += 1
        pet.scene.update(time)
        let (asked, drawn) = run(pet, 2)
        XCTAssertEqual(drawn, asked)
    }

    /// What starts after a wait starts from the beginning: the face does not jump there.
    func testAGlanceAfterAWaitIsAsSmoothAsAnyOther() throws {
        let pet = try makePet(scale: 1)
        run(pet, 1)
        let face = try XCTUnwrap(pet.scene.body.children.first as? SKSpriteNode)
        var last = face.position, longest: CGFloat = 0
        let reach = PetScene.lookRange.x * 210
        for _ in 0..<900 {
            run(pet, 1.0 / 30)
            longest = max(longest, hypot(face.position.x - last.x, face.position.y - last.y))
            last = face.position
        }
        // Eased at 0.002 a second, an ordinary frame takes it a fifth of the way.
        XCTAssertLessThan(longest, reach * 2 * 0.25)
    }
}
