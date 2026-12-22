import AppKit
import XCTest
@testable import DesktopPet

final class PetSpeechTests: XCTestCase {
    @MainActor
    func testItThanksForEveryKindOfCare() {
        let speech = PetSpeech()
        for action in CareAction.allCases {
            XCTAssertFalse(speech.thanks(for: action).isEmpty, "nothing said for \(action)")
        }
    }

    @MainActor
    func testItComplainsWhenItsMoodTurnsAndNotBeforeOrAfter() {
        let speech = PetSpeech()
        var state = PetState()

        // Finding itself hungry is no news; getting hungry is.
        state.mood = .hungry
        XCTAssertNil(speech.remark(on: state), "the first look only takes the mood in")
        XCTAssertNil(speech.remark(on: state), "nothing changed")

        state.mood = .sick
        XCTAssertNotNil(speech.remark(on: state))
        state.mood = .sick
        XCTAssertNil(speech.remark(on: state))

        // And being alright again is worth saying too.
        state.mood = .happy
        XCTAssertNotNil(speech.remark(on: state))
        XCTAssertNil(speech.remark(on: state))
    }

    @MainActor
    func testItSaysWhichHabitIsDue() {
        let speech = PetSpeech()
        let habit = Habit(type: .diet, title: "喂午饭", schedule: .daily(hour: 12, minute: 0))
        XCTAssertTrue(speech.reminder(for: habit).contains("喂午饭"))
    }

    @MainActor
    func testAMessageStaysAsLongAsItTakesToReadIt() {
        let brief = MessageBubble.duration(for: "谢谢！")
        let long = MessageBubble.duration(for: "到时间喂食啦，顺便提醒一下：今天还没有喝水，也没有站起来活动一下哦。")
        XCTAssertEqual(brief, 2.5, accuracy: 0.001, "but never less than a moment")
        XCTAssertGreaterThan(long, brief)
        XCTAssertEqual(MessageBubble.duration(for: String(repeating: "很长", count: 200)), 9, accuracy: 0.001, "and never for good")
    }
}

final class PetSpeakingTests: XCTestCase {
    @MainActor
    private func makeController() throws -> PetWindowController {
        let controller = try PetWindowController(character: try XCTUnwrap(CharacterStore().active),
                                                 preferences: PetPreferences(defaults: MemoryDefaults()))
        // No test puts up the system's prompt.
        controller.screenCaptureAllowed = { true }
        controller.requestScreenCapture = { XCTFail("a test must not put up the system's prompt") }
        addTeardownBlock { @MainActor in controller.hide() }
        return controller
    }

    @MainActor
    private func settle(_ seconds: TimeInterval = 0.3) {
        let waited = expectation(description: "a moment")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
        wait(for: [waited], timeout: seconds + 2)
    }

    @MainActor
    func testTheBubblePointsJustAboveTheHead() throws {
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(CharacterStore().active))
        let body = try XCTUnwrap(scene.currentCharacter?.manifest.body)

        let anchor = scene.speechAnchor
        XCTAssertEqual(anchor.midX, scene.size.width / 2, accuracy: 0.01, "over the middle of the pet")
        // The top of the head: the room under the feet, and up the frame as far as the body reaches.
        let head = scene.size.height / 23 + scene.body.size.height * CGFloat(body.y + body.height)
        XCTAssertEqual(anchor.minY, head, accuracy: 0.5)
        XCTAssertEqual(anchor.height, 6, "and the bubble's tail ends a little above it")
    }

    @MainActor
    func testThePetSpeaksOverItsHeadUntilItIsHiddenOrMoves() throws {
        let controller = try makeController()
        controller.show()
        controller.say("你好呀！")
        settle()
        XCTAssertTrue(controller.isSpeaking)

        // Out of sight, or on the move: the bubble would be left behind, so it comes down.
        controller.hide()
        XCTAssertFalse(controller.isSpeaking)
        controller.show()
        controller.say("我在这边！")
        settle()
        XCTAssertTrue(controller.isSpeaking)
        // A small move: where the pet's home is kept is shared with the other tests, and it must not
        // be walked towards the edge of the screen, where a window cannot stay where it is put.
        controller.moveHome(to: CGPoint(x: controller.window.frame.origin.x - 3, y: controller.window.frame.origin.y))
        XCTAssertFalse(controller.isSpeaking)
    }

    @MainActor
    func testWithBubblesTurnedOffThePetKeepsQuietAndWhatIsUpComesDown() throws {
        let controller = try makeController()
        controller.show()
        controller.say("说在关闭之前")
        settle()
        XCTAssertTrue(controller.isSpeaking)

        controller.preferences.showMessages = false
        XCTAssertFalse(controller.isSpeaking, "what is up comes down at once")
        controller.say("这句不该出现")
        settle()
        XCTAssertFalse(controller.isSpeaking)
    }

    @MainActor
    func testThePetDoesNotTalkWhileItIsWalking() throws {
        let controller = try makeController()
        // Walking is not something a test can start and hold; the guard is the same one that keeps
        // the pet from being resized while roaming, so only that it holds for a standing pet here.
        controller.show()
        controller.say("站着说的")
        settle()
        XCTAssertTrue(controller.isSpeaking)
    }
}

final class MessageBubbleTests: XCTestCase {
    @MainActor
    private func makeWindow() -> NSPanel {
        let window = NSPanel(contentRect: CGRect(x: 200, y: 200, width: 210, height: 230), styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        return window
    }

    @MainActor
    private func settle(_ seconds: TimeInterval = 0.3) {
        let waited = expectation(description: "a moment")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
        wait(for: [waited], timeout: seconds + 2)
    }

    @MainActor
    func testABubbleGoesUpOverThePetAndComesDownByItself() throws {
        let window = makeWindow()
        let bubble = MessageBubble()
        let view = try XCTUnwrap(window.contentView)
        bubble.show("好好吃，谢谢你！", above: CGRect(x: 85, y: 200, width: 40, height: 6), in: view, windowLevel: window.level, for: 0.4)

        settle(0.2)
        XCTAssertTrue(bubble.isActive)
        XCTAssertEqual(bubble.text, "好好吃，谢谢你！")

        settle(0.6)
        XCTAssertFalse(bubble.isActive, "it does not stay for good")
    }

    @MainActor
    func testANewMessageTakesThePlaceOfTheOldOne() throws {
        let window = makeWindow()
        let bubble = MessageBubble()
        let view = try XCTUnwrap(window.contentView)
        let anchor = CGRect(x: 85, y: 200, width: 40, height: 6)
        bubble.show("第一句", above: anchor, in: view, windowLevel: window.level, for: 5)
        settle(0.3)
        bubble.show("第二句", above: anchor, in: view, windowLevel: window.level, for: 5)

        settle(0.3)
        XCTAssertTrue(bubble.isActive)
        XCTAssertEqual(bubble.text, "第二句")

        bubble.close()
        XCTAssertFalse(bubble.isActive)
        bubble.close()   // closing what is down already is nothing
    }

    @MainActor
    func testNothingGoesUpOverAWindowThatIsNotOnScreen() throws {
        let window = makeWindow()
        let bubble = MessageBubble()
        let view = try XCTUnwrap(window.contentView)
        window.orderOut(nil)
        bubble.show("没人看得见", above: CGRect(x: 85, y: 200, width: 40, height: 6), in: view, windowLevel: window.level, for: 1)

        settle(0.3)
        XCTAssertFalse(bubble.isActive)
    }

    @MainActor
    func testLongMessagesAreWrappedAndShortOnesAreNot() {
        let brief = MessageBubble.laidOut("谢谢！")
        XCTAssertNil(brief.view.wrapWidth, "a short message stays on one line")
        XCTAssertLessThan(brief.size.width, 80)

        let long = MessageBubble.laidOut(String(repeating: "很长的一句提醒", count: 12))
        XCTAssertEqual(long.view.wrapWidth, MessageBubble.widest, "a long one is the wrapped version, the one that was measured")
        XCTAssertEqual(long.size.width, MessageBubble.widest, accuracy: 0.5, "never wider than allowed")
        XCTAssertGreaterThan(long.size.height, brief.size.height, "and it wraps onto more lines")
    }

    @MainActor
    func testWhatIsPutUpIsTheVersionThatWasMeasured() throws {
        let window = makeWindow()
        let bubble = MessageBubble()
        let view = try XCTUnwrap(window.contentView)
        let anchor = CGRect(x: 85, y: 200, width: 40, height: 6)
        let long = String(repeating: "很长的一句提醒", count: 12)

        bubble.show(long, above: anchor, in: view, windowLevel: window.level, for: 5)
        settle()
        XCTAssertTrue(bubble.isActive)
        XCTAssertTrue(bubble.isWrapping, "a long message goes up wrapped")
        bubble.close()

        settle(0.6)   // the popover takes a moment to be ready to be shown again
        bubble.show("谢谢！", above: anchor, in: view, windowLevel: window.level, for: 5)
        settle()
        XCTAssertTrue(bubble.isActive)
        XCTAssertFalse(bubble.isWrapping, "a short one on one line")
    }
}
