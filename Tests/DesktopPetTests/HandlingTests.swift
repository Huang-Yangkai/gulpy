import AppKit
import SpriteKit
import XCTest
@testable import DesktopPet

/// Blinking, being picked up and shaken, and being stroked.
final class HandlingTests: XCTestCase {
    // MARK: Blinking

    @MainActor
    private func idleJelly() throws -> PetScene {
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(CharacterStore().characters.first { $0.id == "jelly" }))
        scene.setState(.idle)
        return scene
    }

    /// The moments the eyes shut and how long for, over `seconds` of frames.
    @MainActor
    private func blinks(of scene: PetScene, over seconds: TimeInterval) -> [(at: TimeInterval, length: TimeInterval)] {
        var found: [(at: TimeInterval, length: TimeInterval)] = []
        var shutAt: TimeInterval?
        var time: TimeInterval = 100
        for _ in 0..<Int(seconds * 60) {
            time += 1.0 / 60
            scene.update(time)
            if scene.eyesAreShut, shutAt == nil { shutAt = time }
            if !scene.eyesAreShut, let start = shutAt {
                found.append((start, time - start))
                shutAt = nil
            }
        }
        return found
    }

    @MainActor
    func testItBlinksQuicklyAndNotOnABeat() throws {
        let found = blinks(of: try idleJelly(), over: 30)
        XCTAssertGreaterThanOrEqual(found.count, 5, "every two to six seconds, sometimes twice running")
        for blink in found {
            XCTAssertLessThanOrEqual(blink.length, PetScene.blinkTime + 2.0 / 60, "a blink is quick")
        }
        let gaps = zip(found.dropFirst(), found).map { (($0.at - $1.at) * 10).rounded() }
        XCTAssertGreaterThan(Set(gaps).count, 1, "and the gaps between blinks differ")
    }

    @MainActor
    func testOnlyAnIdlePetBlinks() throws {
        let scene = try idleJelly()
        scene.setState(.hungry)
        XCTAssertTrue(blinks(of: scene, over: 10).isEmpty, "the blink cell has the idle face: other looks keep theirs")
    }

    @MainActor
    func testStretchingShutsTheEyesForAWhile() throws {
        let scene = try idleJelly()
        _ = blinks(of: scene, over: 0.1)
        while scene.eyesAreShut { scene.update(200) }
        let length = scene.stretch()
        XCTAssertGreaterThan(length, 1)
        scene.update(300)
        XCTAssertTrue(scene.eyesAreShut)
        scene.update(300.5)
        XCTAssertTrue(scene.eyesAreShut, "held shut while it stretches")
        scene.update(301.1)
        XCTAssertFalse(scene.eyesAreShut)
    }

    @MainActor
    func testTheFaceIsAlwaysDrawnOverTheBody() throws {
        let scene = try idleJelly()
        let face = try XCTUnwrap(scene.body.children.first as? SKSpriteNode)
        // The view ignores sibling order: only a greater height keeps the face on top.
        XCTAssertGreaterThan(face.zPosition, 0)
    }

    // MARK: Moving in proportion

    @MainActor
    func testAHopIsAsHighAsAsked() {
        let normal = PetScene.walkPose(progress: 0.25)
        let twice = PetScene.walkPose(progress: 0.25, hop: 10)
        XCTAssertEqual(twice.verticalOffset, normal.verticalOffset * 2, accuracy: 0.001)
        XCTAssertEqual(twice.rotation, normal.rotation, "only the height changes")
    }

    // MARK: Shaking

    func testShakingCountsQuickTurnsInARow() {
        var counter = ShakeCounter()
        var time: TimeInterval = 0
        for turn in 0..<6 {
            for _ in 0..<8 {
                time += 1.0 / 60
                counter.add(CGVector(dx: turn % 2 == 0 ? 600 : -600, dy: 0), at: time)
            }
        }
        XCTAssertEqual(counter.mostTurns, 5)
    }

    @MainActor
    func testSlowOrDrawnOutMovementIsNoShaking() {
        var slow = ShakeCounter()
        var time: TimeInterval = 0
        for turn in 0..<8 {
            for _ in 0..<8 {
                time += 1.0 / 60
                slow.add(CGVector(dx: turn % 2 == 0 ? 200 : -200, dy: 0), at: time)
            }
        }
        XCTAssertEqual(slow.mostTurns, 0, "moving it about gently is not shaking it")

        var drawnOut = ShakeCounter()
        time = 0
        for turn in 0..<8 {
            for _ in 0..<60 {
                time += 1.0 / 60
                drawnOut.add(CGVector(dx: 0, dy: turn % 2 == 0 ? 600 : -600), at: time)
            }
        }
        XCTAssertLessThan(drawnOut.mostTurns, PetScene.dizzyingTurns, "a second between turns is carrying it about")
    }

    @MainActor
    private func makeController() throws -> PetWindowController {
        try PetWindowController(character: try XCTUnwrap(CharacterStore().active),
                                preferences: PetPreferences(defaults: MemoryDefaults()))
    }

    @MainActor
    private func carry(_ controller: PetWindowController, shaking: Bool) {
        let window = controller.window
        let start = window.frame.origin
        controller.spriteView.onDragBegan?(CGPoint(x: window.frame.width / 2, y: window.frame.height * 0.6))
        XCTAssertEqual(controller.scene.visualState, .carried, "startled at being picked up")
        var time: TimeInterval = 50
        for frame in 0..<60 {
            // Shaking: eight points a frame, turning every six frames. Otherwise a slow drag.
            let step: CGFloat = shaking ? (frame % 12 < 6 ? -8 : 8) : -1
            window.setFrameOrigin(NSPoint(x: window.frame.minX + step, y: start.y))
            time += 1.0 / 60
            controller.scene.update(time)
        }
        controller.spriteView.onDragEnded?()
        let down = expectation(description: "landed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { down.fulfill() }
        wait(for: [down], timeout: 2)
    }

    @MainActor
    func testShakenHardItIsDizzyAfterLanding() throws {
        let controller = try makeController()
        var handled: [PetWindowController.Handling] = []
        controller.onHandled = { handled.append($0) }
        carry(controller, shaking: true)
        XCTAssertEqual(controller.scene.visualState, .dizzy)
        XCTAssertEqual(handled, [.dizzied])
    }

    @MainActor
    func testCarriedGentlyItIsItselfAgainOnLanding() throws {
        let controller = try makeController()
        var handled: [PetWindowController.Handling] = []
        controller.onHandled = { handled.append($0) }
        carry(controller, shaking: false)
        XCTAssertEqual(controller.scene.visualState, controller.restingState)
        XCTAssertTrue(handled.isEmpty)
    }

    // MARK: Stroking

    func testStrokingIsBackAndForthFarEnough() {
        var strokes = StrokeDetector()
        var time: TimeInterval = 0
        var turns = 0
        for x in [0, 10, 20, 30, 20, 10, 0, 10, 20, 30, 20, 10, 0] as [CGFloat] {
            time += 0.05
            if strokes.add(x: x, at: time, travel: 20) { turns += 1 }
        }
        XCTAssertEqual(turns, 3)
        XCTAssertEqual(strokes.recentTurns, 3)

        var jitter = StrokeDetector()
        for (index, x) in [0, 4, 0, 4, 0, 4, 0, 4].enumerated() {
            XCTAssertFalse(jitter.add(x: CGFloat(x), at: Double(index) * 0.05, travel: 20), "a shaky hand is not stroking")
        }

        var slow = StrokeDetector()
        for (index, x) in [0, 30, 0, 30, 0].enumerated() {
            _ = slow.add(x: CGFloat(x), at: Double(index) * 3, travel: 20)
        }
        XCTAssertLessThanOrEqual(slow.recentTurns, 1, "strokes seconds apart are not one petting")
    }

    /// Moves the pointer across the middle of the pet: `sweeps` times from one side to the other.
    @MainActor
    private func stroke(_ controller: PetWindowController, sweeps: Int, from time: inout TimeInterval) {
        let frame = controller.window.frame
        let y = frame.minY + 80
        var positions: [CGFloat] = []
        for sweep in 0..<sweeps {
            let way: [CGFloat] = stride(from: -30, through: 30, by: 6).map { $0 }
            positions += sweep % 2 == 0 ? way : way.reversed()
        }
        for x in positions {
            time += 1.0 / 30
            controller.updatePetting(at: time, pointer: CGPoint(x: frame.midX + x, y: y), buttonDown: false)
        }
    }

    @MainActor
    func testStrokingThePetPetsItOnceForAsLongAsItGoesOn() throws {
        let controller = try makeController()
        var handled: [PetWindowController.Handling] = []
        controller.onHandled = { handled.append($0) }
        var time: TimeInterval = 10

        stroke(controller, sweeps: 1, from: &time)
        XCTAssertNotEqual(controller.scene.visualState, .petted, "passing over it once is not petting")

        stroke(controller, sweeps: 3, from: &time)
        XCTAssertEqual(controller.scene.visualState, .petted)
        XCTAssertEqual(handled, [.petted])

        stroke(controller, sweeps: 4, from: &time)
        XCTAssertEqual(controller.scene.visualState, .petted, "still enjoying it")
        XCTAssertEqual(handled, [.petted], "one petting, however long it goes on")
    }

    @MainActor
    func testStrokingWithAButtonDownIsNoPetting() throws {
        let controller = try makeController()
        var time: TimeInterval = 10
        let frame = controller.window.frame
        for index in 0..<40 {
            time += 1.0 / 30
            let x = frame.midX + (index % 10 < 5 ? -30 : 30)
            controller.updatePetting(at: time, pointer: CGPoint(x: x, y: frame.minY + 80), buttonDown: true)
        }
        XCTAssertNotEqual(controller.scene.visualState, .petted)
    }

    @MainActor
    func testAMoodChangeDuringAReactionDoesNotLeaveItStuckInIt() throws {
        let controller = try makeController()
        controller.playReaction(.petted, duration: 0.3)
        // The habit engine's mood comes in meanwhile, which also lets the pet roam again.
        controller.setRestingState(.bored)
        let over = expectation(description: "reaction over")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { over.fulfill() }
        wait(for: [over], timeout: 2)
        XCTAssertEqual(controller.scene.visualState, .bored)
    }

    @MainActor
    func testItRemarksOnBeingPettedOnlyNowAndThen() {
        let speech = PetSpeech()
        let start = Date()
        XCTAssertNotNil(speech.petted(at: start))
        XCTAssertNil(speech.petted(at: start.addingTimeInterval(30)))
        XCTAssertNotNil(speech.petted(at: start.addingTimeInterval(PetSpeech.pettedRemarkGap + 1)))
    }
}
