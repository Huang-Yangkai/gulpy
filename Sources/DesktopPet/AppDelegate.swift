import Cocoa
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, HabitEngineDelegate {
    private let characterStore = CharacterStore()
    private lazy var settingsViewModel = SettingsViewModel()
    private var petController: PetWindowController?
    private var settingsWindowController: NSWindowController?
    private var statusItem: NSStatusItem?
    private var habitEngine: HabitEngine?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let character = characterStore.active else {
            showError("无法加载内置角色，请重新构建应用。")
            NSApp.terminate(nil)
            return
        }
        do {
            let pet = try PetWindowController(character: character)
            pet.onDoubleClick = { [weak self] in self?.care(.play) }
            pet.menuProvider = { [weak self] in
                let menu = NSMenu(title: "DesktopPet")
                self?.populate(menu)
                return menu
            }
            petController = pet
            pet.show()
            // Pulls the pet back on screen if its saved position is no longer visible.
            pet.reconcileAfterScreenChange()
        } catch {
            showError(error.localizedDescription)
            NSApp.terminate(nil)
            return
        }

        startHabitEngine(with: ProfileStore.shared.fetchActive() ?? PetProfile(name: "咪咪"))
        setupStatusItem()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    // MARK: - Pet

    private enum Care {
        case feed, play, sleep, groom
    }

    /// Applies one care action to the pet and lets it react.
    private func care(_ kind: Care) {
        guard let engine = habitEngine else { return }
        switch kind {
        case .feed:
            engine.feed()
            petController?.playReaction(.happy, duration: 1.0)
        case .play:
            engine.play()
            petController?.playReaction(.happy, duration: 1.2)
        case .sleep:
            engine.putToSleep()
            petController?.playReaction(.sleepy, duration: 1.6)
        case .groom:
            engine.care()
            petController?.playReaction(.happy, duration: 1.0)
        }
    }

    @objc private func feedPet() { care(.feed) }
    @objc private func playWithPet() { care(.play) }
    @objc private func putPetToSleep() { care(.sleep) }
    @objc private func groomPet() { care(.groom) }

    @objc private func selectCharacter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let character = characterStore.characters.first(where: { $0.id == id }) else { return }
        do {
            characterStore.select(character)
            try petController?.apply(character: character)
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc private func screenParametersChanged() {
        petController?.reconcileAfterScreenChange()
    }

    // MARK: - Habits

    private func startHabitEngine(with profile: PetProfile) {
        // Keeps the pet's current needs, so swapping in a new profile never resets its mood.
        let engine = HabitEngine(profile: profile, initialState: habitEngine?.currentState ?? PetState())
        engine.delegate = self
        engine.start()
        habitEngine = engine
    }

    func habitEngine(_ engine: HabitEngine, didUpdate state: PetState) {
        petController?.setRestingState(PetVisualState.resting(for: state.mood))
        settingsViewModel.update(with: state)
    }

    func habitEngine(_ engine: HabitEngine, shouldNotifyFor habit: Habit, state: PetState) {
        // Nothing can create habits yet, so reminders still have to be built.
    }

    // MARK: - Menus

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.title = "🐾"
        let menu = NSMenu(title: "DesktopPet")
        menu.delegate = self
        statusItem?.menu = menu
    }

    /// Rebuilds the status menu each time it opens, so the character list is never stale.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items { menu.removeItem(item) }
        populate(menu)
    }

    private func populate(_ menu: NSMenu) {
        menu.autoenablesItems = false
        menu.addItem(item("喂食", action: #selector(feedPet)))
        menu.addItem(item("玩耍", action: #selector(playWithPet)))
        menu.addItem(item("哄睡", action: #selector(putPetToSleep)))
        menu.addItem(item("护理", action: #selector(groomPet)))

        menu.addItem(.separator())
        menu.addItem(charactersItem())

        menu.addItem(.separator())
        menu.addItem(item("设置…", action: #selector(openSettings), key: ","))
        menu.addItem(item("隐藏", action: #selector(hidePet), key: "h"))
        menu.addItem(item("显示", action: #selector(showPet)))
        menu.addItem(.separator())
        menu.addItem(item("退出", action: #selector(terminate), key: "q"))
    }

    private func item(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func charactersItem() -> NSMenuItem {
        let item = NSMenuItem(title: "形象", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "形象")
        for character in characterStore.characters {
            let option = self.item(character.manifest.displayName, action: #selector(selectCharacter(_:)))
            option.representedObject = character.id
            option.state = character.id == characterStore.active?.id ? .on : .off
            submenu.addItem(option)
        }
        item.submenu = submenu
        return item
    }

    // MARK: - Settings window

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
                viewModel: settingsViewModel,
                onMoodChanged: { [weak self] mood in
                    self?.petController?.setRestingState(PetVisualState.resting(for: mood))
                },
                onPetGenerated: { [weak self] character in
                    self?.show(character)
                }
            ))
            settingsWindowController = NSWindowController(window: window)
        }
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Switches the desktop pet over to a freshly generated character.
    private func show(_ character: PetCharacter) {
        do {
            try petController?.apply(character: character)
        } catch {
            showError(error.localizedDescription)
            return
        }
        // The new pet was just saved as the most recent profile; run on its habits from now on.
        if let profile = ProfileStore.shared.fetchActive() {
            startHabitEngine(with: profile)
        }
    }

    @objc func hidePet() {
        petController?.hide()
    }

    @objc func showPet() {
        petController?.show()
    }

    @objc func terminate() {
        NSApplication.shared.terminate(nil)
    }

    private func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "DesktopPet"
        alert.informativeText = message
        alert.addButton(withTitle: "知道了")
        alert.runModal()
    }
}
