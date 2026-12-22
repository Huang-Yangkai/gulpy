import SpriteKit
import AppKit
import XCTest
@testable import DesktopPet

/// The time of day, being poked too often, being thrown, and a small pet's face.
final class RhythmTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: hour, minute: minute))!
    }

    // MARK: Hours

    func testTheDayHasItsParts() {
        XCTAssertEqual(DayRhythm.part(of: at(5, 59), calendar: calendar), .night)
        XCTAssertEqual(DayRhythm.part(of: at(6), calendar: calendar), .day)
        XCTAssertEqual(DayRhythm.part(of: at(20, 59), calendar: calendar), .day)
        XCTAssertEqual(DayRhythm.part(of: at(21), calendar: calendar), .evening)
        XCTAssertEqual(DayRhythm.part(of: at(23), calendar: calendar), .night)
    }

    func testItDozesOffOnlyLateAtNightLeftAloneAndContent() {
        func rest(_ mood: PetVisualState, at date: Date, idle minutes: Double, enabled: Bool = true) -> PetVisualState {
            DayRhythm.restingState(for: mood, at: date, lastTouched: date.addingTimeInterval(-minutes * 60),
                                   enabled: enabled, calendar: calendar)
        }
        XCTAssertEqual(rest(.idle, at: at(1), idle: 11), .sleepy)
        XCTAssertEqual(rest(.idle, at: at(1), idle: 5), .idle, "not while someone was about lately")
        XCTAssertEqual(rest(.idle, at: at(15), idle: 60), .idle, "not in the day")
        XCTAssertEqual(rest(.idle, at: at(22), idle: 60), .idle, "only yawning in the evening")
        XCTAssertEqual(rest(.hungry, at: at(1), idle: 60), .hungry, "hunger keeps it awake")
        XCTAssertEqual(rest(.idle, at: at(1), idle: 60, enabled: false), .idle, "and never when the user turned it off")
    }

    func testEveningsAreQuieterAndYawnier() {
        XCTAssertEqual(DayRhythm.restfulness(at: at(15), enabled: true, calendar: calendar), 1)
        XCTAssertGreaterThan(DayRhythm.restfulness(at: at(22), enabled: true, calendar: calendar), 1)
        XCTAssertGreaterThan(DayRhythm.yawnChance(at: at(22), enabled: true, calendar: calendar),
                             DayRhythm.yawnChance(at: at(15), enabled: true, calendar: calendar))
        XCTAssertEqual(DayRhythm.restfulness(at: at(22), enabled: false, calendar: calendar), 1)
    }

    @MainActor
    private func makeController() throws -> PetWindowController {
        try PetWindowController(character: try XCTUnwrap(CharacterStore().active),
                                preferences: PetPreferences(defaults: MemoryDefaults()))
    }

    @MainActor
    func testLeftAloneAtNightItDozesAndAPokeWakesItWithAYawn() throws {
        let controller = try makeController()
        var handled: [PetWindowController.Handling] = []
        controller.onHandled = { handled.append($0) }
        var now = Date()
        // Some time past one at night, wherever the tests run.
        now = Calendar.current.date(bySettingHour: 1, minute: 0, second: 0, of: now)!
        controller.clock = { now }
        controller.touched()
        now += 11 * 60
        controller.applyRestingState()
        XCTAssertEqual(controller.restingState, .sleepy)
        XCTAssertEqual(controller.scene.visualState, .sleepy)
        XCTAssertEqual(handled, [.dozedOff])

        controller.spriteView.onPress?(CGPoint(x: 105, y: 80))
        XCTAssertEqual(controller.restingState, .idle, "awake again")
        XCTAssertEqual(controller.scene.visualState, .yawning, "and yawning")
    }

    @MainActor
    func testASleepyMoodIsNotWokenByAPoke() throws {
        let controller = try makeController()
        controller.setRestingState(.sleepy)
        controller.spriteView.onPress?(CGPoint(x: 105, y: 80))
        XCTAssertEqual(controller.restingState, .sleepy, "tiredness is the habit engine's, not the clock's")
    }

    // MARK: Pokes

    @MainActor
    func testPokedOnceTooOftenItGetsCrossAndWillNotPlay() throws {
        let controller = try makeController()
        var handled: [PetWindowController.Handling] = []
        var played = 0
        controller.onHandled = { handled.append($0) }
        controller.onDoubleClick = { played += 1 }
        for _ in 0..<(PetWindowController.pokesToAnnoy - 1) { controller.spriteView.onPress?(CGPoint(x: 105, y: 80)) }
        XCTAssertNotEqual(controller.scene.visualState, .annoyed, "a few pokes are fine")
        controller.spriteView.onPress?(CGPoint(x: 105, y: 80))
        XCTAssertEqual(controller.scene.visualState, .annoyed)
        XCTAssertEqual(handled, [.annoyed])
        controller.spriteView.onDoubleClick?()
        XCTAssertEqual(played, 0, "no game while it is cross")
    }

    // MARK: Throwing

    @MainActor
    func testASlideSlowsDownAndBouncesOffTheEdge() {
        var x: CGFloat = 500, speed: CGFloat = 1200
        var travelled: CGFloat = 0
        for _ in 0..<120 {
            let step = PetWindowController.slideStep(x: x, speed: speed, step: 1.0 / 60, low: 0, high: 2000)
            travelled += step.x - x
            x = step.x
            speed = step.speed
        }
        XCTAssertEqual(travelled, 1200 / PetWindowController.slideFriction, accuracy: 30, "it goes about speed / friction")
        XCTAssertLessThan(abs(speed), 25, "and has all but stopped after two seconds")

        let bounce = PetWindowController.slideStep(x: 995, speed: 900, step: 1.0 / 60, low: 0, high: 1000)
        XCTAssertTrue(bounce.bounced)
        XCTAssertEqual(bounce.x, 1000)
        XCTAssertLessThan(bounce.speed, 0, "back the way it came")
        XCTAssertLessThan(abs(bounce.speed), 900 * 0.5, "with much less speed")
    }

    @MainActor
    private func drag(_ controller: PetWindowController, by step: CGFloat, frames: Int) {
        let window = controller.window
        controller.spriteView.onDragBegan?(CGPoint(x: window.frame.width / 2, y: window.frame.height * 0.6))
        var time: TimeInterval = 70
        for _ in 0..<frames {
            window.setFrameOrigin(NSPoint(x: window.frame.minX + step, y: window.frame.minY))
            time += 1.0 / 60
            controller.scene.update(time)
        }
        controller.spriteView.onDragEnded?()
    }

    @MainActor
    func testThrownItSlidesOnAndComesToRest() throws {
        let controller = try makeController()
        // Towards whichever side of the screen has more room.
        let visible = try XCTUnwrap(controller.window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame)
        let way: CGFloat = controller.window.frame.midX > visible.midX ? -1 : 1
        drag(controller, by: 22 * way, frames: 12)
        let released = controller.window.frame.minX
        XCTAssertNotNil(controller.slideSpeed, "let go on the move, it is thrown")
        var time: TimeInterval = 300
        for _ in 0..<(4 * 60) {
            time += 1.0 / 60
            controller.updateSlide(at: time)
        }
        XCTAssertNil(controller.slideSpeed, "and comes to rest")
        XCTAssertGreaterThan((controller.window.frame.minX - released) * way, 150, "a good way further on")
    }

    @MainActor
    func testSetDownGentlyItDoesNotSlide() throws {
        let controller = try makeController()
        drag(controller, by: -2, frames: 30)
        XCTAssertNil(controller.slideSpeed)
    }

    // MARK: A small pet's face

    @MainActor
    func testASmallPetsFaceIsShownALittleLarger() throws {
        XCTAssertEqual(PetScene.faceScale(forSize: 1), 1)
        XCTAssertEqual(PetScene.faceScale(forSize: 2), 1, "a big face needs no help")
        XCTAssertEqual(PetScene.faceScale(forSize: 0.5), 1.2, accuracy: 0.001)

        let jelly = try XCTUnwrap(CharacterStore().active)
        let scene = PetScene(size: CGSize(width: PetWindow.contentSize.width / 2, height: PetWindow.contentSize.height / 2))
        try scene.apply(character: jelly)
        let face = try XCTUnwrap(scene.body.children.first as? SKSpriteNode)
        XCTAssertEqual(face.xScale, 1.2, accuracy: 0.001)
        // Grown around its own middle: that point stays where it was, rather than the face being
        // pushed up off the body from the feet.
        let body = try XCTUnwrap(jelly.manifest.body)
        let middle = (CGFloat(body.y + body.height * 0.47) - scene.body.anchorPoint.y) * scene.body.size.height
        XCTAssertEqual(middle * face.yScale + face.position.y, middle, accuracy: 0.01)
        XCTAssertEqual(face.position.x, 0, accuracy: 0.01)
    }

    @MainActor
    func testRemarksOnBeingCrossOrSleepyAreRationed() {
        let speech = PetSpeech()
        let start = Date()
        XCTAssertNotNil(speech.annoyed(at: start))
        XCTAssertNil(speech.annoyed(at: start.addingTimeInterval(20)))
        XCTAssertNotNil(speech.dozingOff(at: start))
        XCTAssertNil(speech.dozingOff(at: start.addingTimeInterval(1800)))
        XCTAssertNotNil(speech.dozingOff(at: start.addingTimeInterval(3700)))
    }
}
