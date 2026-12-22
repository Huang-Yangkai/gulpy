import AppKit
import XCTest
@testable import DesktopPet

final class DownloadTests: XCTestCase {
    private var folder: URL!
    private var elsewhere: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Downloads-" + UUID().uuidString, isDirectory: true)
        folder = root.appendingPathComponent("in", isDirectory: true)
        elsewhere = root.appendingPathComponent("out", isDirectory: true)
        for url in [folder!, elsewhere!] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    private func put(_ name: String, _ text: String = "hello") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @MainActor
    private func wait(_ seconds: TimeInterval, until met: () -> Bool = { false }) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !met(), Date() < end { try await Task.sleep(for: .milliseconds(30)) }
    }

    @MainActor
    private func watch() async throws -> (DownloadWatcher, () -> [String]) {
        final class Box { var names: [String] = []; var worked: Bool? }
        let box = Box()
        let watcher = DownloadWatcher(folder: folder, onArrival: { box.names += $0.map(\.lastPathComponent) }, onAccess: { box.worked = $0 })
        watcher.start()
        addTeardownBlock { watcher.stop() }
        try await wait(5) { box.worked != nil }
        XCTAssertEqual(box.worked, true)
        return (watcher, { box.names })
    }

    @MainActor
    func testOnlyWhatIsNewAndCompleteIsNews() async throws {
        _ = try put("old.txt")
        let (_, news) = try await watch()
        _ = try put("a.zip.crdownload")
        _ = try put(".hidden")
        _ = try put("empty.pdf", "")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("未命名文件夹"), withIntermediateDirectories: true)
        // Saved again by an app that puts a new file in the old one's place.
        try Data("changed".utf8).write(to: folder.appendingPathComponent("old.txt"), options: .atomic)
        let growing = try put("big.bin")
        let handle = try FileHandle(forWritingTo: growing)
        for _ in 0..<8 { // Longer than it takes for a complete one to be noticed.
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("more".utf8))
            try await Task.sleep(for: .milliseconds(450))
        }
        try handle.close()
        XCTAssertEqual(news(), [])
        try FileManager.default.moveItem(at: folder.appendingPathComponent("a.zip.crdownload"), to: folder.appendingPathComponent("a.zip"))
        try await wait(8) { news().count >= 2 }
        XCTAssertEqual(Set(news()), ["a.zip", "big.bin"])
    }

    @MainActor
    func testWhatThePetPutsThereItselfIsNoNews() async throws {
        let old = try put("old.txt")
        let (watcher, news) = try await watch()
        let away = elsewhere.appendingPathComponent("old.txt")
        try FileManager.default.moveItem(at: old, to: away)
        try await wait(1)
        try FileManager.default.moveItem(at: away, to: folder.appendingPathComponent("old 2.txt"))
        watcher.overlook([try put("归档.zip")])
        try await wait(4)
        XCTAssertEqual(news(), [])
    }

    func testItAsksThriceAndNotAboutOldNews() throws {
        var arrivals = NewArrivals()
        let file = try put("a.txt"), gone = folder.appendingPathComponent("gone.txt"), now = Date()
        arrivals.add([file, gone, file], at: now)
        XCTAssertEqual(arrivals.next(at: now), [file], "and nothing about what is no longer there")
        XCTAssertEqual(arrivals.next(at: now), [file])
        XCTAssertEqual(arrivals.next(at: now), [file])
        XCTAssertEqual(arrivals.next(at: now), [])
        arrivals.add([file], at: now)
        XCTAssertEqual(arrivals.next(at: now.addingTimeInterval(NewArrivals.lasts + 1)), [])
    }

    @MainActor
    private func makeDelegate(_ job: Job = .trash) throws -> (AppDelegate, SettingsViewModel, Slime, PetWindowController) {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.soundEnabled = false
        preferences.roamingEnabled = false
        let roster = SlimeRoster(preferences: preferences, defaults: MemoryDefaults(), stomachs: elsewhere.appendingPathComponent("stomachs"))
        let model = SettingsViewModel()
        model.askForDownloadsFolder = { _ in nil }
        let delegate = AppDelegate(settingsViewModel: model, roster: roster, keepsakes: Keepsakes())
        let slime = try XCTUnwrap(delegate.addSlime())
        slime.preferences.job = job
        addTeardownBlock { @MainActor in delegate.removeSlime(slime) }
        return (delegate, model, slime, try XCTUnwrap(slime.pet))
    }

    @MainActor
    func testKeepingLeavesItWhereItIs() async throws {
        let (delegate, _, _, pet) = try makeDelegate(), file = try put("a.txt")
        delegate.arrived([file])
        try await wait(8) { pet.isAsking }
        XCTAssertTrue(pet.isAsking)
        pet.answer(0)
        XCTAssertFalse(pet.isAsking)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try await wait(2.5)
        XCTAssertFalse(pet.isAsking, "settled")
    }

    @MainActor
    func testFilingTakesItToTheFolderOrLeavesItWithoutOne() async throws {
        let (delegate, model, _, pet) = try makeDelegate(), file = try put("a.txt")
        delegate.arrived([file])
        try await wait(8) { pet.isAsking }
        pet.answer(1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "no folder was given: it stays")

        let target = elsewhere!
        model.askForDownloadsFolder = { _ in target }
        delegate.arrived([file])
        try await wait(8) { pet.isAsking }
        pet.answer(1)
        try await wait(5) { FileManager.default.fileExists(atPath: target.appendingPathComponent("a.txt").path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("a.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// Whatever its own work is, a download that is to go is digested, and can be had back until then.
    @MainActor
    func testDeletingHasItDigestedEvenByOneThatPacks() async throws {
        let (delegate, _, slime, pet) = try makeDelegate(.pack), file = try put("a.txt")
        delegate.arrived([file])
        try await wait(8) { pet.isAsking }
        pet.answer(2)
        XCTAssertEqual(slime.stomach.meals.map(\.name), ["a.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let meal = try XCTUnwrap(slime.stomach.meals.first)
        XCTAssertEqual(slime.stomach.spitOut(meal.id)?.place.lastPathComponent, "a.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor
    func testPickedUpItAsksAgainLater() async throws {
        let (delegate, _, _, pet) = try makeDelegate(), file = try put("a.txt")
        delegate.arrived([file])
        try await wait(8) { pet.isAsking }
        pet.spriteView.onDragBegan?(CGPoint(x: 100, y: 60))
        XCTAssertFalse(pet.isAsking)
        pet.spriteView.onDragEnded?()
        try await wait(12) { pet.isAsking }
        XCTAssertTrue(pet.isAsking)
        pet.answer(0)
    }

    /// A click on the button in the bubble, while another app is in front.
    @MainActor
    func testAClickOnAButtonAnswers() async throws {
        let (_, _, _, pet) = try makeDelegate()
        try await wait(6) { pet.isIdle }
        var reply: PetWindowController.Reply?
        pet.ask("?", detail: "a.txt", holding: nil, answers: [("留着", false), ("归档", false), ("删除", true)]) { reply = $0 }
        func bubble() -> NSView? { NSApp.windows.compactMap(\.contentView).flatMap(Self.all).first { $0 is ReadyHostingView<QuestionView> && $0.window?.isVisible == true } }
        try await wait(3) { bubble() != nil }
        try await wait(0.6)
        let view = try XCTUnwrap(bubble()), window = try XCTUnwrap(view.window)
        // The middle one of the three, in the bottom row.
        let row = view.isFlipped ? view.bounds.maxY - 21 : view.bounds.minY + 21
        let place = view.convert(CGPoint(x: view.bounds.midX, y: row), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            NSApp.postEvent(event, atStart: false)
        }
        try await wait(3) {
            if let event = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            return reply != nil
        }
        XCTAssertEqual(reply, .answer(1))
    }

    private static func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    @MainActor
    func testTheButtonsAnswer() {
        var pressed = 0
        let view = QuestionView(title: "?", detail: "a.txt", answers: [.init(title: "留着") { pressed += 1 }])
        view.answers[0].act()
        XCTAssertEqual(pressed, 1)
        XCTAssertTrue(ReadyHostingView(rootView: view).acceptsFirstMouse(for: nil), "at the first click, whatever app is in front")
    }
}
