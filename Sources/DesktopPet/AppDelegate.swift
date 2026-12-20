import Cocoa
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var petWindowManager: PetWindowManager?
    private var settingsWindowController: NSWindowController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        petWindowManager = PetWindowManager()
        petWindowManager?.showWindow()
        setupStatusItem()

        if let profile = ProfileStore.shared.fetchActive() {
            petWindowManager?.loadCustomPet(from: profile)
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.title = "🐾"
        statusItem?.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "设置", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "隐藏", action: #selector(hidePet), keyEquivalent: "h"))
        menu.addItem(NSMenuItem(title: "显示", action: #selector(showPet), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(terminate), keyEquivalent: "q"))
        return menu
    }

    @objc func openSettings() {
        if settingsWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "DesktopPet 设置"
            window.center()
            window.contentView = NSHostingView(rootView: SettingsView(
                onMoodChanged: { [weak self] mood in
                    self?.petWindowManager?.updateMood(mood)
                },
                onPetGenerated: { [weak self] profile in
                    self?.petWindowManager?.loadCustomPet(from: profile)
                }
            ))
            settingsWindowController = NSWindowController(window: window)
        }
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func hidePet() {
        petWindowManager?.hide()
    }

    @objc func showPet() {
        petWindowManager?.show()
    }

    @objc func terminate() {
        NSApplication.shared.terminate(nil)
    }
}
