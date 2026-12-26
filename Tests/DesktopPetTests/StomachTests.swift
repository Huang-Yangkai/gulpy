import AppKit
import SpriteKit
import XCTest
@testable import DesktopPet

/// Eating files: what happens to the real ones, and what is seen of them.
final class StomachTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Stomach-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func file(_ name: String, _ text: String = "hello") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A stomach that only notes what it would have put in the Trash.
    @MainActor
    private func stomach() -> (Stomach, () -> [URL]) {
        let stomach = Stomach()
        let trashed = Noted()
        stomach.trash = { trashed.add($0) }
        return (stomach, { trashed.urls })
    }

    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @MainActor
    func testAFileStaysPutUntilItIsDigestedAndThenGoesToTheTrash() async throws {
        let (stomach, trashed) = stomach()
        let url = try file("a.txt")
        let meal = try stomach.eat(url, at: start).get()
        XCTAssertEqual(meal.duration, 600)
        do { let found = await stomach.digest(at: start.addingTimeInterval(599)); XCTAssertEqual(found, []) }
        XCTAssertEqual(trashed(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        do { let found = await stomach.digest(at: start.addingTimeInterval(600)); XCTAssertEqual(found, [.digested(meal)]) }
        XCTAssertEqual(trashed(), [url])
        XCTAssertTrue(stomach.isEmpty)
    }

    @MainActor
    func testWhatIsSpatOutIsNeverTouched() async throws {
        let (stomach, trashed) = stomach()
        let meal = try stomach.eat(try file("a.txt"), at: start).get()
        XCTAssertEqual(stomach.spitOut(meal.id)?.meal, meal)
        do { let found = await stomach.digest(at: start.addingTimeInterval(9999)); XCTAssertEqual(found, []) }
        XCTAssertEqual(trashed(), [])
    }

    @MainActor
    func testAFileWorkedOnReplacedOrMovedMeanwhileIsLeftAlone() async throws {
        let (stomach, trashed) = stomach()
        let edited = try file("edited.txt"), replaced = try file("replaced.txt"), moved = try file("moved.txt")
        let meals = try [edited, replaced, moved].map { try stomach.eat($0, at: start).get() }
        let handle = try FileHandle(forWritingTo: edited)
        handle.seekToEndOfFile()
        handle.write(Data("more".utf8))
        try handle.close()
        _ = try file("replaced.txt")
        try FileManager.default.moveItem(at: moved, to: folder.appendingPathComponent("elsewhere.txt"))
        do { let found = await stomach.digest(at: start.addingTimeInterval(600)); XCTAssertEqual(found, meals.map { .leftAlone($0) }) }
        XCTAssertEqual(trashed(), [])
    }

    @MainActor
    func testAFolderLookedIntoIsStillDigested() async throws {
        let (stomach, trashed) = stomach()
        let inner = folder.appendingPathComponent("inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        _ = try stomach.eat(inner, at: start).get()
        try Data().write(to: inner.appendingPathComponent(".DS_Store"))
        _ = await stomach.digest(at: start.addingTimeInterval(600))
        XCTAssertEqual(trashed().count, 1)
    }

    @MainActor
    func testAFailureToTrashIsReported() async throws {
        let stomach = Stomach()
        stomach.trash = { _ in throw CocoaError(.featureUnsupported) }
        let url = try file("a.txt")
        let meal = try stomach.eat(url, at: start).get()
        do { let found = await stomach.digest(at: start.addingTimeInterval(600)); XCTAssertEqual(found, [.failed(meal, url)]) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testItOnlyHasRoomForSoManyAndEatsNothingTwice() throws {
        let (stomach, _) = stomach()
        let first = try file("0")
        _ = try stomach.eat(first).get()
        XCTAssertEqual(stomach.refusal(for: first), .alreadyEaten)
        for index in 1..<Stomach.capacity { _ = try stomach.eat(try file("\(index)")).get() }
        XCTAssertEqual(stomach.refusal(for: try file("more")), .full)
        XCTAssertEqual(stomach.refusal(for: folder.appendingPathComponent("nothing")), .missing)
        XCTAssertEqual(stomach.refusal(for: URL(string: "https://example.com/a")!), .missing)
    }

    @MainActor
    func testItWillNotEatWhatMatters() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let precious = ["/", "/System", "/System/Library/CoreServices", "/Users", "/Library", "/usr/bin/true"].map { URL(fileURLWithPath: $0) }
            + [home, home.appendingPathComponent("Desktop"), home.appendingPathComponent("Documents"),
               home.appendingPathComponent("Library/Preferences"), home.appendingPathComponent("Desktop/../Documents"),
               home.appendingPathComponent(".Trash/x"), Bundle.main.bundleURL]
        for url in precious { XCTAssertTrue(Stomach.isPrecious(url), url.path) }
        for path in ["Desktop/a.txt", "Documents/work/a.txt", "Library/Mobile Documents/com~apple~CloudDocs/a.txt"] {
            XCTAssertFalse(Stomach.isPrecious(home.appendingPathComponent(path)), path)
        }
        // A link to something that matters is only a link.
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home)
        XCTAssertFalse(Stomach.isPrecious(link))
    }

    @MainActor
    func testALockedFolderKeepsItsFiles() throws {
        let locked = folder.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let url = locked.appendingPathComponent("a.txt")
        try Data().write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertEqual(Stomach().refusal(for: url), .locked)
    }

    // MARK: Kept meanwhile

    private var kept: URL { folder.appendingPathComponent("kept", isDirectory: true) }

    @MainActor
    private func keeper() -> (Stomach, () -> [URL]) {
        let stomach = Stomach(root: kept), trashed = Noted()
        stomach.trash = { trashed.add($0); try FileManager.default.removeItem(at: $0) }
        return (stomach, { trashed.urls })
    }

    private func leftovers() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: kept.path)) ?? [] }
    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @MainActor
    func testAFileIsGoneAtOnceAndComesBackWhenSpatOut() throws {
        let (stomach, _) = keeper()
        let url = try file("中文 a.tar.gz")
        let meal = try stomach.eat(url).get()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(text(meal.current), "hello")
        XCTAssertEqual(stomach.spitOut(meal.id)?.place.path, url.path)
        XCTAssertEqual(text(url), "hello")
        XCTAssertTrue(stomach.isEmpty)
        XCTAssertEqual(leftovers(), [])
    }

    @MainActor
    func testComingBackItReplacesNothing() throws {
        let (stomach, _) = keeper()
        let url = try file("a.txt", "old")
        let meal = try stomach.eat(url).get()
        _ = try file("a.txt", "new")
        let place = try XCTUnwrap(stomach.spitOut(meal.id)).place
        XCTAssertEqual(place.lastPathComponent, "a 2.txt")
        XCTAssertEqual(text(place), "old")
        XCTAssertEqual(text(url), "new")
    }

    @MainActor
    func testDigestedItGoesToTheTrashFromWhereItWas() async throws {
        let (stomach, trashed) = keeper()
        let url = try file("a.txt")
        let meal = try stomach.eat(url, at: start).get()
        let found = await stomach.digest(at: start.addingTimeInterval(600))
        XCTAssertEqual(found, [.digested(meal)])
        XCTAssertEqual(trashed().map(\.path), [url.path], "so that the Finder can put it back there")
        XCTAssertEqual(leftovers(), [])

        // Something else has taken its place: that is not what goes.
        let second = try stomach.eat(try file("b.txt", "old"), at: start).get()
        let newer = try file("b.txt", "new")
        _ = await stomach.digest(at: start.addingTimeInterval(600))
        XCTAssertEqual(trashed().last?.path, second.current.path)
        XCTAssertEqual(text(newer), "new")
        XCTAssertEqual(leftovers(), [])
    }

    @MainActor
    func testWhatCannotBeDigestedComesBack() async throws {
        let stomach = Stomach(root: kept)
        stomach.trash = { _ in throw CocoaError(.featureUnsupported) }
        let url = try file("a.txt")
        let meal = try stomach.eat(url, at: start).get()
        let failed = await stomach.digest(at: start.addingTimeInterval(600))
        XCTAssertEqual(failed, [.failed(meal, url)])
        XCTAssertEqual(text(url), "hello")
        XCTAssertEqual(leftovers(), [])
    }

    @MainActor
    func testNothingIsLostWhenTheAppStops() async throws {
        let (before, _) = keeper()
        let url = try file("a.txt"), other = folder.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let meals = try [url, other].enumerated().map { try before.eat($1, at: start.addingTimeInterval(Double($0))).get() }

        // The next launch.
        let (after, trashed) = keeper()
        XCTAssertEqual(after.resume().map(\.id), meals.map(\.id))
        XCTAssertEqual(after.meals.map(\.url.path), [url.path, other.path])
        XCTAssertEqual(after.meals.map(\.eatenAt), meals.map(\.eatenAt))
        XCTAssertEqual(after.resume().count, 2, "not taken in twice")
        XCTAssertNotNil(after.spitOut(meals[1].id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        _ = await after.digest(at: start.addingTimeInterval(700))
        XCTAssertEqual(trashed().count, 1)

        // Stopped after noting it down, but before the file was moved: it was never eaten.
        let third = try file("c.txt")
        let own = kept.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: own.appendingPathComponent("file"), withIntermediateDirectories: true)
        try Data("{\"path\":\"\(third.path)\",\"eatenAt\":0,\"duration\":600}".utf8).write(to: own.appendingPathComponent("note.json"))
        XCTAssertEqual(keeper().0.resume(), [])
        XCTAssertEqual(text(third), "hello")
        XCTAssertEqual(leftovers(), [])

        // A folder it can make nothing of is left as it is.
        let odd = kept.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: odd.appendingPathComponent("file"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: odd.appendingPathComponent("file/x"))
        XCTAssertEqual(keeper().0.resume(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: odd.appendingPathComponent("file/x").path))
    }

    // MARK: To a folder instead

    @MainActor
    func testAFullStomachDoesNotHoldUpWhatIsOnlySent() throws {
        let (stomach, _) = stomach()
        for number in 0..<Stomach.capacity { _ = try stomach.eat(file("\(number).txt")).get() }
        let url = try file("more.txt")
        XCTAssertEqual(stomach.refusal(for: url), .full)
        stomach.destination = .folder(FileManager.default.temporaryDirectory)
        XCTAssertNil(stomach.refusal(for: url))
    }

    @MainActor
    func testItCanBeSentToAFolderAndNeverReplacesWhatIsThere() async throws {
        let (stomach, trashed) = stomach()
        let target = folder.appendingPathComponent("收件箱", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try "old".write(to: target.appendingPathComponent("a.tar.gz"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: target.appendingPathComponent("v1.2 图"), withIntermediateDirectories: true)
        stomach.destination = .folder(target)
        let one = try file("a.tar.gz", "new"), two = folder.appendingPathComponent("v1.2 图", isDirectory: true)
        try FileManager.default.createDirectory(at: two, withIntermediateDirectories: true)
        XCTAssertEqual([one, two].map { stomach.refusal(for: $0) }, [nil, nil])
        let places = await stomach.send([one, two], to: target)
        XCTAssertEqual(places.map { $0?.lastPathComponent }, ["a.tar 2.gz", "v1.2 图 2"])
        XCTAssertEqual(trashed(), [])
        XCTAssertTrue(stomach.isEmpty, "nothing is kept: it is there already")
        XCTAssertFalse(FileManager.default.fileExists(atPath: one.path))
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("a.tar.gz"), encoding: .utf8), "old")
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("a.tar 2.gz"), encoding: .utf8), "new")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).count, 4)
    }

    @MainActor
    func testItRefusesWhatCannotBeSentThere() async throws {
        let (stomach, _) = stomach()
        let outer = folder.appendingPathComponent("outer", isDirectory: true), target = outer.appendingPathComponent("target", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        stomach.destination = .folder(target)
        let inside = target.appendingPathComponent("in.txt")
        try Data().write(to: inside)
        XCTAssertEqual(stomach.refusal(for: inside), .alreadyThere)
        XCTAssertEqual(stomach.refusal(for: target), .alreadyThere)
        XCTAssertEqual(stomach.refusal(for: outer), .alreadyThere)
        let url = try file("a.txt")
        XCTAssertNil(stomach.refusal(for: url))
        try FileManager.default.removeItem(at: target)
        let places = await stomach.send([url], to: target)
        XCTAssertEqual(places, [nil], "the folder has gone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "so it stays where it was")
        XCTAssertEqual(stomach.refusal(for: url), .noFolder)
    }

    @MainActor
    func testACopyGoesThereAndTheFileStays() async throws {
        let (stomach, trashed) = stomach()
        let target = folder.appendingPathComponent("收件箱", isDirectory: true), whole = folder.appendingPathComponent("相册", isDirectory: true)
        for new in [target, whole] { try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true) }
        try "old".write(to: target.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "in it".write(to: whole.appendingPathComponent("1.txt"), atomically: true, encoding: .utf8)
        let one = try file("a.txt", "new")
        stomach.destination = .folder(target, copying: true)
        XCTAssertEqual([one, whole].map { stomach.refusal(for: $0) }, [nil, nil])
        let places = await stomach.send([one, whole, folder.appendingPathComponent("none.txt")], to: target, copying: true)
        XCTAssertEqual(places.map { $0?.lastPathComponent }, ["a 2.txt", "相册", nil])
        XCTAssertEqual(try String(contentsOf: one, encoding: .utf8), "new", "still there")
        XCTAssertEqual(try String(contentsOf: whole.appendingPathComponent("1.txt"), encoding: .utf8), "in it")
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("a.txt"), encoding: .utf8), "old", "never replaced")
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("a 2.txt"), encoding: .utf8), "new")
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("相册/1.txt"), encoding: .utf8), "in it")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).count, 3, "nothing half done is left")
        XCTAssertEqual(trashed(), [])

        // What is in there already is not doubled, nor is a folder copied into itself.
        XCTAssertEqual(stomach.refusal(for: target.appendingPathComponent("a.txt")), .alreadyThere)
        XCTAssertEqual(stomach.refusal(for: folder), .alreadyThere)
    }

    @MainActor
    func testWhatCannotBeTakenAwayCanStillBeCopied() async throws {
        let (stomach, _) = stomach()
        let shut = folder.appendingPathComponent("shut", isDirectory: true), target = folder.appendingPathComponent("to", isDirectory: true)
        for new in [shut, target] { try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true) }
        let url = try file("shut/a.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: shut.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shut.path) }
        stomach.destination = .folder(target)
        XCTAssertEqual(stomach.refusal(for: url), .locked)
        stomach.destination = .folder(target, copying: true)
        XCTAssertNil(stomach.refusal(for: url))
        // Nor do a locked file and a folder that may not be written to get stuck on the way.
        let locked = try file("锁.txt")
        chflags(locked.path, UInt32(UF_IMMUTABLE))
        let copies = [target.appendingPathComponent("锁.txt"), target.appendingPathComponent("shut")]
        defer {
            for file in [locked, copies[0]] { chflags(file.path, 0) }
            chmod(copies[1].path, 0o755)
        }
        let places = await stomach.send([url, locked, shut], to: target, copying: true)
        XCTAssertEqual(places.map { $0?.lastPathComponent }, ["a.txt", "锁.txt", "shut"])
        XCTAssertEqual(try String(contentsOf: copies[1].appendingPathComponent("a.txt"), encoding: .utf8), "hello")
        XCTAssertFalse(FileManager.default.isWritableFile(atPath: copies[1].path), "the copies are like the originals")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: copies[0].path)[.immutable] as? Bool, true)
    }

    @MainActor
    func testTheFolderIsAskedForOnceAndTheSettingsPersist() throws {
        let defaults = MemoryDefaults()
        let model = SettingsViewModel(preferences: PetPreferences(defaults: defaults))
        XCTAssertEqual(model.job, .trash, "the Trash until told otherwise")
        XCTAssertEqual(model.preferences.digestionTime, 600)
        var answer: URL?, asked = 0
        model.askForFolder = { _ in asked += 1; return answer }
        model.job = .folder
        XCTAssertEqual(model.job, .trash, "none was chosen")
        answer = folder
        model.job = .folder
        XCTAssertEqual(model.job, .folder)
        XCTAssertEqual(model.digestedFolder?.path, folder.path)
        model.job = .trash
        model.job = .folder
        XCTAssertEqual(asked, 2, "remembered meanwhile")
        model.preferences.digestionTime = 60
        XCTAssertFalse(model.preferences.sendsCopies, "files are moved until told otherwise")
        model.preferences.sendsCopies = true
        let reloaded = PetPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.job, .folder)
        XCTAssertEqual(reloaded.digestedFolderPath, folder.path)
        XCTAssertEqual(reloaded.digestionTime, 60)
        XCTAssertTrue(reloaded.sendsCopies)
    }

    // MARK: A file on its way

    @MainActor
    func testAFileDragIsToldFromOtherPresses() {
        let watcher = FileDragWatcher()
        var count = 5, files = true
        watcher.changeCount = { count }
        watcher.holdsFiles = { files }
        watcher.holdsScraps = { false }
        XCTAssertFalse(watcher.isDragging(buttonDown: false, ownPress: false, at: 0))
        XCTAssertFalse(watcher.isDragging(buttonDown: true, ownPress: false, at: 1), "only a press, whatever an old drag left there")
        count = 6
        XCTAssertTrue(watcher.isDragging(buttonDown: true, ownPress: false, at: 2))
        XCTAssertFalse(watcher.isDragging(buttonDown: false, ownPress: false, at: 3))
        XCTAssertFalse(watcher.isDragging(buttonDown: true, ownPress: false, at: 4), "the next press is no drag yet")
        count = 7
        files = false
        XCTAssertFalse(watcher.isDragging(buttonDown: true, ownPress: false, at: 5), "text, say")
    }

    @MainActor
    func testItWatchesAFileComeNearAndOpensItsMouth() throws {
        let controller = try PetWindowController(character: try XCTUnwrap(CharacterStore().characters.first { $0.id == "jelly" }),
                                                 preferences: PetPreferences(defaults: MemoryDefaults()))
        defer { controller.hide() }
        var room = true
        controller.hasRoomForFiles = { room }
        let middle = CGPoint(x: controller.window.frame.midX, y: controller.window.frame.minY + controller.window.frame.height * 0.27)
        var time = 100.0
        func hold(_ distance: CGFloat, dragging: Bool = true, for seconds: Double = 0.1) {
            for _ in 0..<Int(seconds * 60) { time += 1.0 / 60; controller.updateFood(at: time, pointer: CGPoint(x: middle.x + distance, y: middle.y), dragging: dragging) }
        }
        hold(900)
        XCTAssertEqual(controller.food, .none)
        hold(300)
        XCTAssertEqual(controller.food, .seen)
        XCTAssertTrue(controller.scene.watchesPointer)
        XCTAssertNotEqual(controller.scene.visualState, .eating)
        hold(100)
        XCTAssertEqual(controller.food, .near)
        XCTAssertEqual(controller.scene.visualState, .eating)
        hold(300)
        XCTAssertNotEqual(controller.scene.visualState, .eating, "going away again")
        hold(100)
        hold(100, dragging: false, for: 0.2)
        XCTAssertEqual(controller.scene.visualState, .eating, "let go: perhaps into its mouth")
        hold(100, dragging: false, for: 0.5)
        XCTAssertEqual(controller.food, .none)
        XCTAssertFalse(controller.scene.watchesPointer)
        XCTAssertNotEqual(controller.scene.visualState, .eating)

        // What it has turned down it takes no more notice of, until the next one.
        hold(100)
        controller.onFilesOffered = { _ in false }
        XCTAssertEqual(controller.spriteView.onFilesOver?([folder]), false)
        hold(100)
        XCTAssertEqual(controller.food, .none)
        hold(100, dragging: false)
        room = false
        hold(100)
        XCTAssertEqual(controller.food, .none, "it is full")
    }

    // MARK: What is seen

    @MainActor
    private func place(_ origin: CGPoint = .zero) -> Belly.Place {
        Belly.Place(point: { CGPoint(x: 100 + $0.x * 100, y: 20 + $0.y * 100) }, bodyHeight: 100, angle: 0, windowOrigin: origin, tint: .green)
    }

    @MainActor
    func testItGoesFromWhereItWasDroppedIntoTheBellyAndDissolvesThere() throws {
        let belly = Belly()
        var now = start
        belly.clock = { now }
        let id = UUID()
        belly.swallow(id: id, picture: nil, from: CGPoint(x: 180, y: 160), eatenAt: start, duration: 600)
        belly.update(1, place: place())
        XCTAssertEqual(belly.position(of: id), CGPoint(x: 180, y: 160))
        var time = 1.0
        while time < 3 { time += 1.0 / 60; belly.update(time, place: place()) }
        let inside = try XCTUnwrap(belly.position(of: id))
        XCTAssertEqual(inside.x, 147, accuracy: 5)
        XCTAssertEqual(inside.y, 43, accuracy: 5)
        let node = try XCTUnwrap(belly.root.children.first as? SKSpriteNode)
        let fresh = node.size.width
        now = start.addingTimeInterval(300)
        belly.update(time + 0.02, place: place())
        XCTAssertEqual(try XCTUnwrap(belly.progress(of: id)), 0.5, accuracy: 0.001)
        XCTAssertLessThan(node.size.width, fresh)
        belly.spitOut(id)
        for _ in 0..<60 { time += 1.0 / 60; belly.update(time + 0.02, place: place()) }
        XCTAssertTrue(belly.isEmpty, "out again, and gone")
    }

    /// However many there are, its face can be seen: the mouth is at 0.31, the cheeks are 0.31 to either side.
    @MainActor
    func testWhatIsInTheBellyLeavesTheFaceFree() throws {
        let belly = Belly(), ids = (0..<3).map { _ in UUID() }
        for id in ids { belly.hold(id: id, picture: nil, eatenAt: Belly.kept, duration: 1) }
        for step in 0..<300 {
            belly.update(1 + Double(step) / 30, place: place())
            for id in ids {
                let at = try XCTUnwrap(belly.position(of: id)), half = try XCTUnwrap(belly.look(of: id)).size.width / 2
                let box = CGRect(x: at.x - half, y: at.y - half, width: half * 2, height: half * 2)
                XCTAssertFalse(box.intersects(CGRect(x: 88, y: 49, width: 24, height: 60)), "\(box) over the mouth or eyes")
            }
        }
    }

    @MainActor
    func testItSloshesWhenThePetIsMovedButStaysInside() throws {
        let belly = Belly()
        let id = UUID()
        belly.swallow(id: id, picture: nil, from: .zero, eatenAt: Date(), duration: 600)
        var time = 1.0
        for _ in 0..<120 { time += 1.0 / 60; belly.update(time, place: place()) }
        var least = CGFloat.infinity, most = -CGFloat.infinity, x: CGFloat = 0
        for step in 0..<240 {
            time += 1.0 / 60
            // Jerked aside, then held still.
            if step < 20 { x += 12 }
            belly.update(time, place: place(CGPoint(x: x, y: 0)))
            let at = try XCTUnwrap(belly.position(of: id)).x
            least = min(least, at)
            most = max(most, at)
        }
        XCTAssertLessThan(least, 143.5, "left behind")
        XCTAssertGreaterThan(most, 150, "and swings past")
        XCTAssertGreaterThan(least, 140)
        XCTAssertLessThan(most, 154, "the skin is at 175, and it is 38 wide")
        XCTAssertEqual(try XCTUnwrap(belly.position(of: id)).x, 147, accuracy: 3, "before it comes to rest")
    }

    @MainActor
    func testThePetOpensItsMouthEatsAndGoesBackToNormal() throws {
        let jelly = try XCTUnwrap(CharacterStore().characters.first { $0.id == "jelly" })
        XCTAssertNotEqual(jelly.manifest.frames(for: .eating), [0])
        let controller = try PetWindowController(character: jelly, preferences: PetPreferences(defaults: MemoryDefaults()))
        defer { controller.hide() }
        let url = try file("a.txt")
        controller.onFilesOffered = { $0 == [url] }
        controller.onFilesDropped = { [weak controller] _, point in
            controller?.swallow([.init(id: UUID(), picture: nil, eatenAt: Date(), duration: 600)], at: point)
            return true
        }
        XCTAssertEqual(controller.spriteView.onFilesOver?([folder]), false)
        XCTAssertNotEqual(controller.scene.visualState, .eating)
        XCTAssertEqual(controller.spriteView.onFilesOver?([url]), true)
        XCTAssertEqual(controller.scene.visualState, .eating)
        controller.spriteView.onFilesLeft?()
        XCTAssertNotEqual(controller.scene.visualState, .eating, "taken away again")
        _ = controller.spriteView.onFilesOver?([url])
        XCTAssertEqual(controller.spriteView.onFilesDropped?([url], CGPoint(x: 100, y: 100)), true)
        XCTAssertEqual(controller.scene.belly.count, 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(controller.scene.visualState, .chewing)
        RunLoop.main.run(until: Date().addingTimeInterval(2.1))
        XCTAssertFalse([PetVisualState.chewing, .eating].contains(controller.scene.visualState))
    }

    /// The system offers what is dragged only to windows below it: any higher, the pet opened its
    /// mouth, but nothing could be put in.
    @MainActor
    func testThePetFloatsBelowWhatIsDraggedButAboveMenus() {
        XCTAssertLessThan(PetWindow.alwaysOnTopLevel.rawValue, Int(CGWindowLevelForKey(.draggingWindow)))
        XCTAssertGreaterThan(PetWindow.alwaysOnTopLevel.rawValue, Int(CGWindowLevelForKey(.popUpMenuWindow)))
    }

    @MainActor
    func testFilesAreDraggedInButNotLinks() throws {
        let view = PetSpriteView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        var offered: [[URL]] = [], dropped: [URL] = [], left = 0
        view.onFilesOver = { offered.append($0); return true }
        view.onFilesLeft = { left += 1 }
        view.onFilesDropped = { files, point in dropped = files; return point == CGPoint(x: 40, y: 50) }
        let url = try file("中文 名字.txt")
        let drag = FakeDrag([url as NSURL])
        XCTAssertEqual(view.draggingEntered(drag), .generic)
        XCTAssertEqual(offered.map { $0.map(\.path) }, [[url.path]])
        view.draggingExited(drag)
        view.draggingEnded(drag)
        XCTAssertEqual(left, 1, "told once")
        XCTAssertFalse(view.performDragOperation(drag), "nothing is over it any more")
        _ = view.draggingEntered(drag)
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(dropped.map(\.path), [url.path])
        view.draggingEnded(drag)
        XCTAssertEqual(left, 1, "eaten, not taken away")

        XCTAssertEqual(view.draggingEntered(FakeDrag([NSURL(string: "https://example.com")!])), [])
        view.copiesFiles = { true }
        XCTAssertEqual(view.draggingEntered(drag), .copy, "never a move, which might have the other app take the file away")
        XCTAssertEqual(view.draggingUpdated(drag), .copy)
        view.onFilesOver = { _ in false }
        XCTAssertEqual(view.draggingEntered(drag), [], "it does not want it")
    }
}

/// The files a stand-in for the Trash was given, from whatever thread.
private final class Noted: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [URL] = []
    var urls: [URL] { lock.withLock { list } }
    func add(_ url: URL) { lock.withLock { list.append(url) } }
}

/// A drag carrying the given things, let go at (40, 50).
final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("StomachTests-\(UUID().uuidString)"))
    init(_ things: [NSPasteboardWriting]) {
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(things)
    }
    deinit { draggingPasteboard.releaseGlobally() }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggingLocation: NSPoint { NSPoint(x: 40, y: 50) }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
