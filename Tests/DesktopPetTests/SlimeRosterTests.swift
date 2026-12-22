import AppKit
import SwiftUI
import XCTest
@testable import DesktopPet

final class SlimeRosterTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Slimes-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor
    private func roster(_ defaults: UserDefaults) -> SlimeRoster {
        SlimeRoster(preferences: PetPreferences(defaults: defaults), defaults: defaults,
                    stomachs: folder.appendingPathComponent("stomachs", isDirectory: true))
    }
    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url
    }

    @MainActor
    func testThereAreUpToThreeAndTheyAreRemembered() throws {
        let defaults = MemoryDefaults()
        let slimes = roster(defaults)
        XCTAssertEqual(slimes.slimes.count, 1, "only the one there always was")
        slimes.first.preferences.bodyColorHex = "#7CC4F5"
        slimes.first.preferences.scale = 0.5
        let second = try XCTUnwrap(slimes.add()), third = try XCTUnwrap(slimes.add())
        XCTAssertNil(slimes.add(), "no more than three")
        XCTAssertEqual(second.preferences.scale, 0.5, "as large as the first")
        let colours = slimes.slimes.compactMap(\.preferences.bodyColorHex)
        XCTAssertEqual(Set(colours).count, 3, "each of its own colour")

        let again = roster(defaults)
        XCTAssertEqual(again.slimes.map(\.id), [Slime.firstID, second.id, third.id])
        XCTAssertEqual(again.slimes.compactMap(\.preferences.bodyColorHex), colours)
        XCTAssertEqual(again.slimes.map(\.preferences.name), [nil, second.preferences.name, third.preferences.name])
    }

    @MainActor
    func testSomeSettingsAreItsOwnAndTheRestAreShared() throws {
        let defaults = MemoryDefaults()
        let slimes = roster(defaults)
        let first = slimes.first.preferences
        let second = try XCTUnwrap(slimes.add()).preferences, third = try XCTUnwrap(slimes.add()).preferences
        second.scale = 1.7
        second.digestedToFolder = true
        second.digestedFolderPath = "/tmp/a"
        second.digestionTime = 60
        second.savedOrigin = CGPoint(x: 5, y: 6)
        XCTAssertEqual(first.scale, 1)
        XCTAssertFalse(first.digestedToFolder)
        XCTAssertNil(third.digestedFolderPath)
        XCTAssertNil(first.savedOrigin)

        var heard: [PetPreferences.Key] = []
        third.observe { heard.append($0) }
        second.soundVolume = 0.25
        first.personality = .lazy
        for preferences in [first, second, third] {
            XCTAssertEqual(preferences.soundVolume, 0.25)
            XCTAssertEqual(preferences.personality, .lazy)
        }
        XCTAssertEqual(heard, [.soundVolume, .personality], "told once of each")
        let again = roster(defaults)
        XCTAssertEqual(again.slimes.map(\.preferences.scale), [1, 1.7, 1])
        XCTAssertEqual(again.slimes.map(\.preferences.soundVolume), [0.25, 0.25, 0.25])
        XCTAssertEqual(again.slimes[1].preferences.savedOrigin, CGPoint(x: 5, y: 6))
    }

    @MainActor
    func testOneThatIsLetGoLeavesNothingBehind() throws {
        let defaults = MemoryDefaults()
        let slimes = roster(defaults)
        let second = try XCTUnwrap(slimes.add())
        second.preferences.savedOrigin = .zero
        let key = "desktoppet.slime.\(second.id).name"
        XCTAssertNotNil(defaults.object(forKey: key))
        slimes.remove(slimes.first)
        XCTAssertEqual(slimes.slimes.count, 2, "the first stays")
        slimes.remove(second)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertNil(second.preferences.savedOrigin)
        XCTAssertEqual(roster(defaults).slimes.count, 1)
        slimes.first.preferences.soundVolume = 0.1
        XCTAssertNotEqual(second.preferences.soundVolume, 0.1, "and it no longer listens")
    }

    @MainActor
    func testEachGoesOnWithItsOwnFilesAndTheFirstWithThoseOfOneThatIsGone() throws {
        let defaults = MemoryDefaults()
        let slimes = roster(defaults)
        let second = try XCTUnwrap(slimes.add())
        let a = try slimes.first.stomach.eat(file("a.txt")).get(), b = try second.stomach.eat(file("b.txt")).get()
        slimes.remove(second)
        XCTAssertEqual(slimes.slimes.count, 2, "not with a file in its stomach")

        let again = roster(defaults)
        again.resume()
        XCTAssertEqual(again.slimes.map { $0.meals.map(\.id) }, [[a.id], [b.id]])

        defaults.set([String](), forKey: "desktoppet.slimes")
        let alone = roster(defaults)
        alone.resume()
        XCTAssertEqual(Set(alone.first.meals.map(\.id)), [a.id, b.id], "no file is forgotten")
    }

    /// Dropped on one that sends files to a folder, they are there at once, however many; dropped on
    /// one that deletes, they are digested.
    @MainActor
    func testFilesGoWhereTheOneThatIsGivenThemSendsThem() async throws {
        let slimes = roster(MemoryDefaults())
        slimes.first.preferences.soundEnabled = false
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: slimes)
        let second = try XCTUnwrap(delegate.addSlime()), third = try XCTUnwrap(delegate.addSlime())
        defer { for slime in [second, third] { delegate.removeSlime(slime) } }
        let place = folder.appendingPathComponent("归档", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        second.preferences.digestedFolderPath = place.path
        second.preferences.digestedToFolder = true

        let files = try (1...5).map { try file("\($0).txt") }, view = try XCTUnwrap(second.pet?.spriteView)
        XCTAssertEqual(view.onFilesOver?(files), true)
        let start = Date()
        XCTAssertEqual(view.onFilesDropped?(files, CGPoint(x: 50, y: 50)), true)
        func arrived() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: place.path).sorted() }
        while try arrived().count < 5, Date().timeIntervalSince(start) < 3 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try arrived(), ["1.txt", "2.txt", "3.txt", "4.txt", "5.txt"])
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "at once, not when it has been shown going down")
        XCTAssertTrue(second.stomach.isEmpty)
        while second.pet?.scene.belly.isEmpty == false, Date().timeIntervalSince(start) < 6 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(second.pet?.scene.belly.isEmpty, true, "and nothing is left to be seen of them")

        let unwanted = try file("旧.txt")
        XCTAssertEqual(third.pet?.spriteView.onFilesDropped?([unwanted], CGPoint(x: 50, y: 50)), true)
        XCTAssertEqual(third.stomach.meals.map(\.name), ["旧.txt"])
    }

    @MainActor
    func testOneComesAlongBesideTheFirstAndGoesAgain() throws {
        let defaults = MemoryDefaults()
        let preferences = PetPreferences(defaults: defaults)
        preferences.soundEnabled = false
        preferences.roamingEnabled = false
        let model = SettingsViewModel(preferences: preferences)
        let slimes = roster(defaults)
        slimes.first.preferences.soundEnabled = false
        let delegate = AppDelegate(settingsViewModel: model, roster: slimes)
        delegate.presentSettings()
        let settings = try XCTUnwrap(delegate.settingsWindow)
        defer { settings.close() }

        let second = try XCTUnwrap(delegate.addSlime())
        let window = try XCTUnwrap(second.pet?.window)
        XCTAssertTrue(window.isVisible)
        let third = try XCTUnwrap(delegate.addSlime())
        XCTAssertNil(delegate.addSlime())
        XCTAssertEqual(third.pet?.window.isVisible, true)

        XCTAssertEqual(slimes.slimes.compactMap { $0.pet?.glassLook.wash }, [AppDelegate.washAmongOthers, AppDelegate.washAmongOthers])

        let own = NSMenu(), all = NSMenu()
        _ = try second.stomach.eat(file("a.txt")).get()
        _ = try third.stomach.eat(file("b.txt")).get()
        delegate.populate(own, for: second)
        delegate.populate(all)
        XCTAssertEqual(own.items.first?.title, "吐出「a.txt」", "its own files only")
        XCTAssertEqual(all.items.first?.submenu?.items.map(\.title), ["全部", "", "a.txt", "b.txt"])

        delegate.removeSlime(second)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(slimes.slimes.map(\.id), [Slime.firstID, third.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("a.txt").path), "what it ate is back")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("b.txt").path))
        delegate.removeSlime(third)
        XCTAssertEqual(slimes.slimes.count, 1)
    }

    @MainActor
    func testOneThatIsLetGoIsLetGoOfInMemory() throws {
        let slimes = roster(MemoryDefaults())
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: slimes)
        slimes.first.preferences.soundEnabled = false
        weak var pet: PetWindowController?
        try autoreleasepool {
            let second = try XCTUnwrap(delegate.addSlime())
            pet = second.pet
            XCTAssertNotNil(pet)
            delegate.removeSlime(second)
        }
        let gone = expectation(for: NSPredicate { _, _ in pet == nil }, evaluatedWith: nil)
        wait(for: [gone], timeout: 8)
    }

    @MainActor
    func testTheSettingsAreAboutTheChosenOne() throws {
        let slimes = roster(MemoryDefaults())
        let model = SettingsViewModel()
        model.roster = slimes
        model.reloadCharacters()
        model.onAddSlime = { slimes.add() }
        model.addSlime()
        let second = slimes.slimes[1]
        XCTAssertTrue(model.chosen === second, "the new one, to be told what it is for")
        model.bodyColor = Color(red: 1, green: 138.0 / 255, blue: 0)
        XCTAssertEqual(second.preferences.bodyColorHex, "#FF8A00")
        XCTAssertNil(slimes.first.preferences.bodyColorHex)
        slimes.remove(second)
        XCTAssertTrue(model.chosen === slimes.first)
    }
}
