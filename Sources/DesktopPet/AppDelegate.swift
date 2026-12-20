import Cocoa
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, HabitEngineDelegate {
    private let characterStore = CharacterStore()
    private let preferences = PetPreferences.shared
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
            let pet = try PetWindowController(character: character, preferences: preferences)
            pet.onDoubleClick = { [weak self] in self?.care(.play) }
            pet.onSound = { [weak self] sound in self?.play(sound) }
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
        wireSettings()

        // Settle the "launch at login" switch before reacting to it, so that correcting a stale
        // value does not look like the user flipping it.
        syncLaunchAtLogin()
        preferences.observe { [weak self] key in self?.preferenceChanged(key) }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Handy while working on the panel: `open -a DesktopPet --args --settings [page]`
        // opens it at launch, optionally on a given page (0 = 外观, 1 = 行为, 2 = 养成 …).
        // And `--care feed|play|sleep|groom` does that once, shortly after launch, to see how it reacts.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--care"),
           index + 1 < ProcessInfo.processInfo.arguments.count,
           let action = CareAction(rawValue: ProcessInfo.processInfo.arguments[index + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.care(action) }
        }

        // `--demo carry` lifts the pet, slides it sideways and drops it, to see how being carried looks.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo"),
           index + 1 < ProcessInfo.processInfo.arguments.count,
           ProcessInfo.processInfo.arguments[index + 1] == "carry" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.petController?.demoCarry() }
        }

        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--settings") {
            let page = ProcessInfo.processInfo.arguments.dropFirst(index + 1).first.flatMap { Int($0) } ?? 0
            openSettings(page: page)
        }
    }

    // MARK: - Pet

    /// Applies one care action to the pet and lets it react.
    private func care(_ action: CareAction) {
        guard let engine = habitEngine else { return }
        switch action {
        case .feed: engine.feed()
        case .play: engine.play()
        case .sleep: engine.putToSleep()
        case .groom: engine.care()
        }
        play(action == .sleep ? .sleep : .happy)
        let reaction = action.reaction
        petController?.playReaction(reaction.state, duration: reaction.duration, effect: action.effect)
    }

    private func play(_ sound: PetSound) {
        guard preferences.soundEnabled else { return }
        PetSoundPlayer.play(sound, volume: preferences.soundVolume)
    }

    @objc private func feedPet() { care(.feed) }
    @objc private func playWithPet() { care(.play) }
    @objc private func putPetToSleep() { care(.sleep) }
    @objc private func groomPet() { care(.groom) }

    @objc private func selectCharacter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        activate(id)
    }

    /// Switches the pet on screen to another character.
    private func activate(_ id: String) {
        guard let character = characterStore.characters.first(where: { $0.id == id }) else { return }
        do {
            characterStore.select(character)
            try petController?.apply(character: character)
            settingsViewModel.reloadCharacters()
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
        settingsViewModel.update(with: engine.currentState)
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
        if let icon = StatusBarIcon.load() {
            statusItem?.button?.image = icon
        } else {
            // Only when the resource bundle cannot be found; the silhouette is the normal case.
            statusItem?.button?.title = "🐾"
        }
        let menu = NSMenu(title: "DesktopPet")
        menu.delegate = self
        statusItem?.menu = menu
    }

    /// Rebuilds the status menu each time it opens, so nothing in it is ever stale.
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
        menu.addItem(sizesItem())
        let roaming = item("在附近走动", action: #selector(toggleRoaming))
        roaming.state = preferences.roamingEnabled ? .on : .off
        menu.addItem(roaming)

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

    private func sizesItem() -> NSMenuItem {
        let item = NSMenuItem(title: "大小", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "大小")
        for (label, scale) in zip(["小", "中", "大", "特大"], PetWindowController.scales) {
            let option = self.item(label, action: #selector(selectScale(_:)))
            option.representedObject = scale
            option.state = abs(preferences.scale - Double(scale)) < 0.001 ? .on : .off
            submenu.addItem(option)
        }
        item.submenu = submenu
        return item
    }

    @objc private func selectScale(_ sender: NSMenuItem) {
        guard let scale = sender.representedObject as? CGFloat else { return }
        petController?.setScale(scale)
    }

    @objc private func toggleRoaming() {
        preferences.roamingEnabled.toggle()
    }

    // MARK: - Preferences handled here

    private func preferenceChanged(_ key: PetPreferences.Key) {
        guard key == .launchAtLogin else { return }
        do {
            if preferences.launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Put the switch back to how things really are, then explain.
            preferences.launchAtLogin = SMAppService.mainApp.status == .enabled
            showError("无法修改开机启动设置：\(error.localizedDescription)")
        }
    }

    /// Makes the switch in the panel match what the system is set to do.
    private func syncLaunchAtLogin() {
        switch SMAppService.mainApp.status {
        case .enabled: preferences.launchAtLogin = true
        case .notRegistered, .notFound: preferences.launchAtLogin = false
        default: break
        }
    }

    // MARK: - Settings window

    private func wireSettings() {
        settingsViewModel.onPetGenerated = { [weak self] character in
            self?.showGenerated(character)
        }
        settingsViewModel.onSelectCharacter = { [weak self] character in
            self?.activate(character.id)
        }
        settingsViewModel.onCare = { [weak self] action in
            self?.care(action)
        }
    }

    @objc func openSettings(page: Int = 0) {
        if settingsWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 740),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "DesktopPet 设置"
            // Tall enough for the longest page; it can be made larger, but not smaller than this.
            window.contentMinSize = NSSize(width: 520, height: 640)
            window.center()
            window.contentView = NSHostingView(rootView: SettingsView(viewModel: settingsViewModel, initialPage: page))
            settingsWindowController = NSWindowController(window: window)
        }
        settingsViewModel.reloadCharacters()
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Switches the desktop pet over to a freshly generated character.
    private func showGenerated(_ character: PetCharacter) {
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
