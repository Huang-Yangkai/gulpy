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
    func testTheyAreRemembered() throws {
        let defaults = MemoryDefaults()
        let slimes = roster(defaults)
        XCTAssertEqual(slimes.slimes.count, 1, "only the one there always was")
        slimes.first.preferences.bodyColorHex = "#7CC4F5"
        slimes.first.preferences.scale = 0.5
        let second = slimes.add(), third = slimes.add()
        XCTAssertEqual(second.preferences.scale, 0.5, "as large as the first")
        let colours = slimes.slimes.compactMap(\.preferences.bodyColorHex)
        XCTAssertEqual(Set(colours).count, 3, "each of its own colour")

        let again = roster(defaults)
        XCTAssertEqual(again.slimes.map(\.id), [Slime.firstID, second.id, third.id])
        XCTAssertEqual(again.slimes.compactMap(\.preferences.bodyColorHex), colours)
        XCTAssertEqual(again.slimes.map(\.preferences.name), [nil, second.preferences.name, third.preferences.name])
    }

    @MainActor
    func testThereCanBeAnyNumberEachWithANameOfItsOwn() throws {
        let defaults = MemoryDefaults(), slimes = roster(defaults), colours = SlimeRoster.colours.count
        for _ in 0..<(colours * 2 + 1) { slimes.add() }
        let names = slimes.slimes.compactMap(\.preferences.name)
        XCTAssertEqual(names.count, colours * 2 + 1)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(Array(names[colours...(colours + 1)]), ["天蓝 2", "葡萄 2"])
        XCTAssertEqual(names.last, "天蓝 3")
        for colour in SlimeRoster.colours {
            let of = slimes.slimes.filter { $0.preferences.bodyColorHex == colour.hex }.count
            XCTAssertTrue((2...3).contains(of), "spread over all colours")
        }
        XCTAssertEqual(roster(defaults).slimes.map(\.id), slimes.slimes.map(\.id))
    }

    /// Side by side while there is room, and on screen in any case.
    @MainActor
    func testNewOnesFindAPlaceUntilThereIsNoneAndThenTheLeastCrowded() throws {
        let slimes = roster(MemoryDefaults())
        slimes.first.preferences.roamingEnabled = false
        slimes.first.preferences.soundEnabled = false
        slimes.first.preferences.scale = 2
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: slimes, keepsakes: Keepsakes(), pocket: Pocket())
        defer { for slime in slimes.slimes.dropFirst() { delegate.removeSlime(slime) } }
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        var middles: [CGFloat] = []
        for _ in 0..<8 {
            let frame = try XCTUnwrap(delegate.addSlime()?.pet?.window).frame
            XCTAssertGreaterThanOrEqual(frame.midX, screen.minX)
            XCTAssertLessThanOrEqual(frame.midX, screen.maxX)
            XCTAssertFalse(middles.contains { abs($0 - frame.midX) < 8 }, "never right on top of another")
            middles.append(frame.midX)
        }
    }

    @MainActor
    func testTheMemoryInUseIsKnown() throws {
        let used = try XCTUnwrap(MemoryUse.now)
        XCTAssertTrue((5_000_000...5_000_000_000).contains(used), "\(used)")
    }

    @MainActor
    func testSomeSettingsAreItsOwnAndTheRestAreShared() throws {
        let defaults = MemoryDefaults()
        let slimes = roster(defaults)
        let first = slimes.first.preferences
        let second = slimes.add().preferences, third = slimes.add().preferences
        second.scale = 1.7
        second.job = .folder
        second.digestedFolderPath = "/tmp/a"
        second.digestionTime = 60
        second.sendsCopies = true
        second.savedOrigin = CGPoint(x: 5, y: 6)
        XCTAssertEqual(first.scale, 1)
        XCTAssertEqual(first.job, .trash)
        XCTAssertEqual([first, third].map(\.sendsCopies), [false, false])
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
        let second = slimes.add()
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
        let second = slimes.add()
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
        second.preferences.job = .folder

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

    // MARK: - Putting them away

    @MainActor
    func testWhoIsPutAwayIsRememberedAndOneIsAlwaysLeft() throws {
        let defaults = MemoryDefaults(), slimes = roster(defaults)
        let first = slimes.first, second = slimes.add(), third = slimes.add()
        slimes.putAway(first)
        slimes.putAway(third)
        XCTAssertEqual(slimes.out.map(\.id), [second.id])
        XCTAssertEqual(roster(defaults).out.map(\.id), [second.id], "after a relaunch as well")

        slimes.putAway(second)
        XCTAssertTrue(slimes.areHidden)
        XCTAssertEqual(slimes.out.count, 0)
        XCTAssertEqual(roster(defaults).out.map(\.id), [second.id], "the last one is only hidden for now")
        slimes.showAgain()
        XCTAssertEqual(slimes.out.map(\.id), [second.id], "just those that were out before")

        slimes.hideAll()
        slimes.callOut(third)
        XCTAssertEqual(slimes.out.map(\.id), [third.id], "called out while all are hidden, it comes alone")
        slimes.remove(third)
        XCTAssertEqual(slimes.out.map(\.id), [Slime.firstID], "the only one out is gone: the first takes its place")
        slimes.callAllOut()
        XCTAssertEqual(slimes.out.count, 2)

        for slime in slimes.slimes { slime.preferences.isAway = true }
        XCTAssertEqual(roster(defaults).out.map(\.id), [Slime.firstID], "never a launch with nobody there")
    }

    @MainActor
    func testOnePutAwayComesBackJustAsItWas() throws {
        let slimes = roster(MemoryDefaults()), pocket = Pocket()
        slimes.first.preferences.soundEnabled = false
        slimes.first.preferences.roamingEnabled = false
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: slimes, keepsakes: Keepsakes(), pocket: pocket)
        let second = try XCTUnwrap(delegate.addSlime()), third = try XCTUnwrap(delegate.addSlime())
        defer { for slime in [second, third] { delegate.removeSlime(slime) } }
        second.preferences.bodyColorHex = "#123456"
        second.preferences.name = "小明"
        second.preferences.setScale(0.8)
        let meal = try second.stomach.eat(file("a.txt")).get()
        let held = try XCTUnwrap(pocket.take([file("b.txt")], for: second.id))
        let window = try XCTUnwrap(second.pet?.window), place = window.frame

        delegate.setOut(false, second)
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(second.pet, "it costs nothing while it is away")
        XCTAssertEqual(third.pet?.window.isVisible, true, "the others stay")
        XCTAssertEqual(second.stomach.meals.map(\.id), [meal.id])

        delegate.setOut(true, second)
        let pet = try XCTUnwrap(second.pet)
        XCTAssertTrue(pet.window.isVisible)
        XCTAssertEqual(pet.window.frame.minX, place.minX, accuracy: 1)
        XCTAssertEqual(pet.window.frame.minY, place.minY, accuracy: 1)
        XCTAssertEqual(pet.window.frame.width, place.width, accuracy: 1)
        XCTAssertEqual(second.preferences.name, "小明")
        XCTAssertEqual(second.preferences.bodyColorHex, "#123456")
        XCTAssertNotNil(pet.scene.belly.progress(of: meal.id), "what it ate is in its belly again")
        XCTAssertNotNil(pet.scene.belly.progress(of: held.id), "and what it holds")
    }

    @MainActor
    func testHidingAllAndShowingThemLeavesThoseThatWerePutAwayWhereTheyAre() throws {
        let slimes = roster(MemoryDefaults())
        slimes.first.preferences.soundEnabled = false
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: slimes, keepsakes: Keepsakes(), pocket: Pocket())
        let second = try XCTUnwrap(delegate.addSlime()), third = try XCTUnwrap(delegate.addSlime())
        defer {
            for slime in [second, third] { delegate.removeSlime(slime) }
            slimes.first.pet?.dismiss()
        }
        func shown() -> [String] { slimes.slimes.filter { $0.pet?.window.isVisible == true }.map(\.id) }
        delegate.keepOnly(second)
        XCTAssertEqual(shown(), [second.id])
        delegate.hidePet()
        XCTAssertEqual(shown(), [])
        delegate.showPet()
        XCTAssertEqual(shown(), [second.id])
        delegate.callAllOut()
        XCTAssertEqual(shown(), [Slime.firstID, second.id, third.id])

        delegate.keepOnly(third)
        delegate.removeSlime(third)
        XCTAssertEqual(shown(), [Slime.firstID], "someone is always there")
    }

    @MainActor
    func testTheMenusSayWhoIsOut() throws {
        let slimes = roster(MemoryDefaults())
        slimes.first.preferences.careEnabled = false
        slimes.first.preferences.name = "果冻"
        let second = slimes.add()
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: slimes, keepsakes: Keepsakes(), pocket: Pocket())
        func menu(_ slime: Slime? = nil) -> NSMenu {
            let menu = NSMenu()
            delegate.populate(menu, for: slime)
            return menu
        }
        XCTAssertEqual(menu().items.map(\.title), ["设置…", "", "显示哪些", "全部隐藏", "退出"])
        XCTAssertEqual(menu(second).items.map(\.title), ["设置…", "", "显示哪些", "只留「天蓝」", "隐藏「天蓝」", "退出"])
        slimes.putAway(second)
        let who = try XCTUnwrap(menu().items[2].submenu)
        XCTAssertEqual(who.items.map(\.title), ["果冻", "天蓝", "", "全部叫出来"])
        XCTAssertEqual(who.items.prefix(2).map(\.state), [.on, .off])
        XCTAssertEqual(menu().items[3].title, "隐藏")
        slimes.hideAll()
        XCTAssertEqual(menu().items[3].title, "显示")
    }
}
