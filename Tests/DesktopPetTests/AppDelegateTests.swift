import AppKit
import XCTest
@testable import DesktopPet

final class AppDelegateTests: XCTestCase {
    @MainActor
    private func makeDelegate() throws -> AppDelegate {
        // The panel's view model with a store of its own, so that nothing of the user's is touched.
        AppDelegate(settingsViewModel: SettingsViewModel(profileStore: try ProfileStore(inMemory: true)))
    }

    @MainActor
    func testTheSettingsPanelIsLetGoOfOnceItIsClosed() throws {
        let delegate = try makeDelegate()
        XCTAssertNil(delegate.settingsWindow)

        delegate.presentSettings(page: 1)
        let window = try XCTUnwrap(delegate.settingsWindow)
        XCTAssertTrue(window.isVisible)
        addTeardownBlock { @MainActor in window.close() }

        window.close()
        XCTAssertNil(delegate.settingsWindow, "a closed panel is not kept in memory")

        // And it is made again, as a new one, the next time it is opened.
        delegate.presentSettings(page: 2)
        let again = try XCTUnwrap(delegate.settingsWindow)
        XCTAssertTrue(again !== window)
        again.close()
        XCTAssertNil(delegate.settingsWindow)
    }

    @MainActor
    func testAWindowOfSomeOtherKindClosingDoesNotTouchTheSettingsPanel() throws {
        let delegate = try makeDelegate()
        delegate.presentSettings()
        let window = try XCTUnwrap(delegate.settingsWindow)
        addTeardownBlock { @MainActor in window.close() }

        let other = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: other))
        XCTAssertTrue(delegate.settingsWindow === window)
    }

    @MainActor
    func testWithoutCareThereIsNothingToCareForInTheMenu() throws {
        let defaults = MemoryDefaults()
        let preferences = PetPreferences(defaults: defaults)
        preferences.careEnabled = false
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(profileStore: try ProfileStore(inMemory: true)),
                                   roster: SlimeRoster(preferences: preferences, defaults: defaults, stomachs: nil))
        let menu = NSMenu()
        delegate.populate(menu)
        XCTAssertEqual(menu.items.map(\.title), ["设置…", "", "隐藏", "退出"])
    }

    @MainActor
    func testTheMenuIsShort() throws {
        let menu = NSMenu()
        try makeDelegate().populate(menu)
        XCTAssertEqual(menu.items.map(\.title), ["照顾", "设置…", "", "隐藏", "退出"])
        XCTAssertEqual(menu.items[0].submenu?.items.map(\.title), ["喂食", "玩耍", "哄睡", "护理"])
    }
}
