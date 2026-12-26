import AppKit
import XCTest
@testable import DesktopPet

final class FileToolsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Tools-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func file(_ path: String, _ text: String = "hello") throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    private func picture(of text: String) throws -> Data {
        let image = NSImage(size: NSSize(width: 520, height: 160), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            (text as NSString).draw(at: NSPoint(x: 24, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            return true
        }
        return try XCTUnwrap(image.tiffRepresentation)
    }
    private func names(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }

    // MARK: Packing

    func testItPacksBesideTheFilesAndLeavesThemAlone() async throws {
        let one = try file("报告.txt"), other = try file("别处/报告.txt", "other")
        let single = try await Packer.pack([one])
        XCTAssertEqual(single.path, folder.appendingPathComponent("报告.txt.zip").path)
        let again = try await Packer.pack([one])
        XCTAssertEqual(again.lastPathComponent, "报告.txt 2.zip", "never over another")
        let both = try await Packer.pack([one, other])
        XCTAssertEqual(both.lastPathComponent, "归档.zip")
        XCTAssertEqual(try String(contentsOf: one, encoding: .utf8), "hello")
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "other")

        let out = folder.appendingPathComponent("out", isDirectory: true)
        let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", both.path, out.path])
        ditto.waitUntilExit()
        XCTAssertEqual(try names(out), ["报告 2.txt", "报告.txt"], "both, though they have the same name")
    }

    func testChineseNamesAreMarkedAsUTF8ForWindows() async throws {
        let files = [try file("报告.txt"), try file("plain.txt")]
        let archive = try await Packer.pack(files), data = [UInt8](try Data(contentsOf: archive))
        let marked = zip(data.indices, data).filter { index, _ in
            index + 30 < data.count && Array(data[index..<index + 4]) == [0x50, 0x4B, 3, 4]
        }.map { index, _ -> (String, Bool) in
            let length = Int(data[index + 26]) | Int(data[index + 27]) << 8
            return (String(decoding: data[index + 30..<index + 30 + length], as: UTF8.self), data[index + 7] & 0x08 != 0)
        }
        XCTAssertEqual(marked.first { $0.0 == "报告.txt" }?.1, true)
        XCTAssertEqual(marked.first { $0.0 == "plain.txt" }?.1, false)
        let check = try Process.run(URL(fileURLWithPath: "/usr/bin/unzip"), arguments: ["-tqq", archive.path])
        check.waitUntilExit()
        XCTAssertEqual(check.terminationStatus, 0, "still a sound archive")
    }

    func testAMissingFileMakesNoArchive() async throws {
        let missing = folder.appendingPathComponent("no.txt")
        do {
            _ = try await Packer.pack([missing])
            XCTFail("there was nothing to pack")
        } catch {}
        XCTAssertEqual(try names(folder), [])
    }

    func testArchivesAreTold() {
        for name in ["a.zip", "A.ZIP", "b.tar.gz", "c.tgz"] { XCTAssertTrue(Packer.isArchive(URL(fileURLWithPath: "/" + name)), name) }
        for name in ["a.txt", "zip", "a.zip.txt"] { XCTAssertFalse(Packer.isArchive(URL(fileURLWithPath: "/" + name)), name) }
    }

    // MARK: Reading

    func testItReadsChineseAndEnglish() async throws {
        let text = await TextReader.read([try picture(of: "你好史莱姆 Hello")])
        XCTAssertTrue(text.contains("你好"), text)
        XCTAssertTrue(text.contains("Hello"), text)
        let nothing = await TextReader.read([Data("no picture".utf8)])
        XCTAssertEqual(nothing, "")
    }

    // MARK: Remembering

    @MainActor
    func testItRemembersTheLatestAndForgetsWhenTold() throws {
        let store = folder.appendingPathComponent("k.json")
        let kept = Keepsakes(file: store)
        for number in 0..<25 { kept.add("第 \(number) 条") }
        kept.add("第 10 条")
        XCTAssertEqual(kept.items.count, Keepsakes.limit)
        XCTAssertEqual(kept.items.prefix(2).map(\.text), ["第 10 条", "第 24 条"], "moved to the front, not there twice")
        XCTAssertFalse(kept.add("  \n"))
        XCTAssertFalse(kept.add(String(repeating: "a", count: Keepsakes.longest + 1)))
        XCTAssertEqual(Keepsakes(file: store).items, kept.items)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: store.path)[.posixPermissions] as? Int, 0o600)
        kept.forgetAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path))
    }

    // MARK: Fed to a slime

    @MainActor
    private func makeDelegate(_ job: Job) throws -> (AppDelegate, Slime, Keepsakes) {
        let defaults = MemoryDefaults(), preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.soundEnabled = false
        let roster = SlimeRoster(preferences: preferences, defaults: defaults, stomachs: folder.appendingPathComponent("stomachs"))
        let kept = Keepsakes()
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: roster, keepsakes: kept)
        let slime = try XCTUnwrap(delegate.addSlime())
        slime.preferences.job = job
        addTeardownBlock { @MainActor in delegate.removeSlime(slime) }
        return (delegate, slime, kept)
    }

    @MainActor
    func testTextAndLinksAreRememberedWhateverItDoesWithFiles() throws {
        let (delegate, slime, kept) = try makeDelegate(.trash)
        var copied: [String] = []
        delegate.copy = { copied.append($0) }
        let view = try XCTUnwrap(slime.pet?.spriteView)
        for thing in ["一段文字" as NSString, NSURL(string: "https://example.com/a")!] as [NSPasteboardWriting] {
            let drag = FakeDrag([thing])
            XCTAssertEqual(view.draggingEntered(drag), .copy, "never a move, which would take the text out of its document")
            XCTAssertEqual(view.draggingUpdated(drag), .copy)
            XCTAssertTrue(view.performDragOperation(drag))
        }
        XCTAssertEqual(kept.items.map(\.text), ["https://example.com/a", "一段文字"])
        XCTAssertEqual(copied, [], "not before it is asked for")

        let menu = NSMenu()
        delegate.populate(menu, for: slime)
        let option = try XCTUnwrap(menu.items.first { $0.title == "复制记着的" }?.submenu?.items[1])
        XCTAssertEqual(option.title, "一段文字")
        NSApplication.shared.sendAction(try XCTUnwrap(option.action), to: option.target, from: option)
        XCTAssertEqual(copied, ["一段文字"])
    }

    @MainActor
    func testWhatAPasswordManagerMarksIsLeftAlone() throws {
        let (_, slime, kept) = try makeDelegate(.trash)
        let secret = NSPasteboardItem()
        secret.setString("hunter2", forType: .string)
        secret.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        XCTAssertEqual(slime.pet?.spriteView.draggingEntered(FakeDrag([secret])), [])
        XCTAssertEqual(kept.items, [])
    }

    @MainActor
    func testOneThatReadsCopiesTheWritingInAPicture() async throws {
        let (delegate, slime, kept) = try makeDelegate(.read)
        var copied: [String] = []
        delegate.copy = { copied.append($0) }
        let url = folder.appendingPathComponent("截图.tiff"), view = try XCTUnwrap(slime.pet?.spriteView)
        try picture(of: "Gulpy 2026").write(to: url)
        XCTAssertEqual(view.onFilesOver?([try file("a.txt")]), false, "that is no picture")
        XCTAssertEqual(view.onFilesDropped?([url], CGPoint(x: 50, y: 50)), true)
        // The system prepares its models for every new build, which takes long when the Mac is busy.
        let start = Date()
        while copied.isEmpty, Date().timeIntervalSince(start) < 180 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(try XCTUnwrap(copied.first).contains("Gulpy"))
        XCTAssertEqual(kept.items.map(\.text), copied)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(slime.stomach.isEmpty)
    }

    @MainActor
    func testOneThatPacksPutsAnArchiveBesideThem() async throws {
        let (_, slime, _) = try makeDelegate(.pack)
        let files = [try file("a.txt"), try file("b.txt")], archive = folder.appendingPathComponent("归档.zip")
        XCTAssertEqual(slime.pet?.spriteView.onFilesDropped?(files, CGPoint(x: 50, y: 50)), true)
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: archive.path) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(try names(folder).filter { $0 != "stomachs" }, ["a.txt", "b.txt", "归档.zip"])
    }

    @MainActor
    func testOneThatSendsCopiesLeavesTheFileUntilToldToMoveIt() async throws {
        let (_, slime, _) = try makeDelegate(.folder)
        let target = folder.appendingPathComponent("归档", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        slime.preferences.digestedFolderPath = target.path
        slime.preferences.sendsCopies = true
        let url = try file("a.txt"), view = try XCTUnwrap(slime.pet?.spriteView)
        XCTAssertEqual(view.draggingEntered(FakeDrag([url as NSURL])), .copy)
        XCTAssertEqual(view.onFilesDropped?([url], CGPoint(x: 50, y: 50)), true)
        for _ in 0..<100 where try names(target).isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(try names(target), ["a.txt"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        slime.preferences.sendsCopies = false
        XCTAssertEqual(view.draggingEntered(FakeDrag([url as NSURL])), .generic)
        XCTAssertEqual(view.onFilesDropped?([url], CGPoint(x: 50, y: 50)), true)
        for _ in 0..<100 where try names(target).count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(try names(target), ["a 2.txt", "a.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: Settings

    @MainActor
    func testOneThatSentFilesBeforeThereWereJobsStillDoes() {
        let defaults = MemoryDefaults()
        XCTAssertEqual(PetPreferences(defaults: defaults).job, .trash)
        defaults.set(true, forKey: "desktoppet.pref.digestedToFolder")
        let preferences = PetPreferences(defaults: defaults)
        XCTAssertEqual(preferences.job, .folder)
        preferences.job = .trash
        XCTAssertEqual(PetPreferences(defaults: defaults).job, .trash)
    }

    func testItDressesUpForChristmas() {
        func day(_ month: Int, _ day: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))! }
        XCTAssertTrue(Holiday.isChristmas(day(12, 24)))
        XCTAssertFalse(Holiday.isChristmas(day(12, 27)))
        XCTAssertFalse(Holiday.isChristmas(day(11, 24)))
    }
}
