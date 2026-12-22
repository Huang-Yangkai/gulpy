import AppKit
import XCTest
@testable import DesktopPet

@MainActor
final class PocketTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Pocket-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url
    }
    private func names(_ files: [URL]) -> [String] { files.map(\.lastPathComponent) }

    // MARK: What is noted down

    func testItFindsFilesAgainAfterTheyWereMovedAndAfterARestart() throws {
        let store = folder.appendingPathComponent("pocket.json"), pocket = Pocket(store: store)
        let a = try file("a.txt"), b = try file("b.txt")
        let bundle = try XCTUnwrap(pocket.take([a, b], for: "first"))
        XCTAssertEqual(bundle.name, "a.txt 等 2 个")
        try FileManager.default.moveItem(at: a, to: folder.appendingPathComponent("改名.txt"))
        let later = Pocket(store: store)
        XCTAssertEqual(later.bundles, [bundle])
        XCTAssertEqual(names(later.files(in: bundle.id)), ["改名.txt", "b.txt"])
        try FileManager.default.removeItem(at: b)
        XCTAssertEqual(names(later.files(in: bundle.id)), ["改名.txt"], "without what is gone")
        later.letGo([bundle.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("改名.txt").path), "never the file itself")
    }

    func testAFileInTheTrashIsGone() throws {
        let pocket = Pocket(), a = try file("a.txt")
        let trash = folder.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let bundle = try XCTUnwrap(pocket.take([a], for: "first"))
        try FileManager.default.moveItem(at: a, to: trash.appendingPathComponent("a.txt"))
        XCTAssertEqual(pocket.files(in: bundle.id), [])
    }

    // MARK: In a slime

    private func makeDelegate() throws -> (AppDelegate, Slime) {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.soundEnabled = false
        let roster = SlimeRoster(preferences: preferences, defaults: MemoryDefaults(), stomachs: folder.appendingPathComponent("stomachs"))
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: roster, keepsakes: Keepsakes(), pocket: Pocket())
        let slime = try XCTUnwrap(delegate.addSlime())
        slime.preferences.job = .hold
        addTeardownBlock { @MainActor in delegate.removeSlime(slime) }
        return (delegate, slime)
    }

    /// Feeds it, and lets that go down. Returns where in the window it has come to lie.
    private func give(_ files: [URL], to slime: Slime, _ pocket: Pocket) throws -> (UUID, CGPoint) {
        let pet = try XCTUnwrap(slime.pet), before = pocket.bundles.count
        pet.spriteView.isPaused = true
        XCTAssertEqual(pet.spriteView.onFilesOver?(files), true)
        XCTAssertEqual(pet.spriteView.onFilesDropped?(files, CGPoint(x: 60, y: 60)), true)
        XCTAssertEqual(pocket.bundles.count, before + 1)
        let id = try XCTUnwrap(pocket.bundles.last?.id)
        let start = ProcessInfo.processInfo.systemUptime
        for frame in 0..<90 { pet.scene.update(start + Double(frame) / 30) }
        let spot = try XCTUnwrap(pet.scene.belly.position(of: id))
        return (id, pet.scene.convertPoint(toView: spot))
    }

    func testWhatItHoldsStaysWhereItIsAndIsPulledOutInOneGo() throws {
        let (delegate, slime) = try makeDelegate()
        let files = [try file("a.txt"), try file("b.txt")], view = try XCTUnwrap(slime.pet?.spriteView)
        let (id, spot) = try give(files, to: slime, delegate.pocket)
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(slime.stomach.isEmpty, "it does not digest them")
        XCTAssertEqual(slime.pet?.scene.belly.progress(of: id), 0)

        XCTAssertEqual(view.heldItem?(spot), id)
        XCTAssertNil(view.heldItem?(CGPoint(x: spot.x, y: spot.y + 60)), "the rest of it is for moving it about")
        let pull = try XCTUnwrap(view.onPullBegan?(id))
        XCTAssertEqual(names(pull.files), ["a.txt", "b.txt"])
        XCTAssertNotNil(pull.picture)
        slime.pet?.scene.update(ProcessInfo.processInfo.systemUptime + 4)
        XCTAssertNil(slime.pet?.scene.belly.position(of: id), "it is under the pointer now")

        view.onPullEnded?(id, false)
        slime.pet?.scene.update(ProcessInfo.processInfo.systemUptime + 4.1)
        XCTAssertNotNil(slime.pet?.scene.belly.position(of: id), "nobody took it: back it goes")
        XCTAssertEqual(delegate.pocket.bundles.count, 1)

        view.onPullEnded?(id, true)
        XCTAssertEqual(delegate.pocket.bundles, [])
        XCTAssertEqual(slime.pet?.scene.belly.count, 0)
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "moving them is up to who took them")
    }

    func testPullingOutWhatIsGoneLetsGoOfIt() throws {
        let (delegate, slime) = try makeDelegate(), a = try file("a.txt")
        let (id, _) = try give([a], to: slime, delegate.pocket)
        try FileManager.default.removeItem(at: a)
        XCTAssertNil(slime.pet?.spriteView.onPullBegan?(id))
        XCTAssertEqual(delegate.pocket.bundles, [])
        XCTAssertEqual(slime.pet?.scene.belly.count, 0)
    }

    func testItHoldsThreeAndNothingTwiceAndThenEatsNothingEither() throws {
        let (delegate, slime) = try makeDelegate(), view = try XCTUnwrap(slime.pet?.spriteView)
        let first = try file("0.txt")
        _ = try give([first], to: slime, delegate.pocket)
        XCTAssertEqual(view.onFilesOver?([first]), false, "it has that one")
        for number in 1...2 { _ = try give([try file("\(number).txt")], to: slime, delegate.pocket) }
        XCTAssertEqual(slime.pet?.hasRoomForFiles?(), false)
        XCTAssertEqual(view.onFilesOver?([try file("3.txt")]), false)
        slime.preferences.job = .trash
        XCTAssertEqual(slime.pet?.hasRoomForFiles?(), false, "they share the one belly")
        XCTAssertEqual(view.onFilesDropped?([try file("4.txt")], .zero), false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("4.txt").path))
    }

    func testTheMenuLetsGoOfThem() throws {
        let (delegate, slime) = try makeDelegate(), a = try file("a.txt")
        _ = try give([a], to: slime, delegate.pocket)
        let menu = NSMenu()
        delegate.populate(menu, for: slime)
        let option = try XCTUnwrap(menu.items.first { $0.title == "放下「a.txt」" })
        NSApplication.shared.sendAction(try XCTUnwrap(option.action), to: option.target, from: option)
        XCTAssertEqual(delegate.pocket.bundles, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }

    func testLettingASlimeGoLetsGoOfWhatItHolds() throws {
        let (delegate, slime) = try makeDelegate(), a = try file("a.txt")
        _ = try give([a], to: slime, delegate.pocket)
        delegate.removeSlime(slime)
        XCTAssertEqual(delegate.roster.slimes.count, 1)
        XCTAssertEqual(delegate.pocket.bundles, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }
}
