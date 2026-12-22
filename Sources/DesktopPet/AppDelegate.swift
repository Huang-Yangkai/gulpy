import Cocoa
import ServiceManagement
import SpriteKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, HabitEngineDelegate, NSWindowDelegate {
    private let characterStore = CharacterStore()
    private let preferences = PetPreferences.shared
    /// Behind the settings window. Made the first time it is wanted, so that starting the pet does
    /// not pay for it, unless a test brings its own.
    private let givenSettingsViewModel: SettingsViewModel?
    private lazy var settingsViewModel = givenSettingsViewModel ?? SettingsViewModel()
    private var petController: PetWindowController?
    private var settingsWindowController: NSWindowController?
    /// The settings window, while there is one.
    var settingsWindow: NSWindow? { settingsWindowController?.window }

    init(settingsViewModel: SettingsViewModel? = nil) {
        givenSettingsViewModel = settingsViewModel
        super.init()
    }
    private var statusItem: NSStatusItem?
    private var habitEngine: HabitEngine?
    private let speech = PetSpeech()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let character = characterStore.active else {
            showError("无法加载内置角色，请重新构建应用。")
            NSApp.terminate(nil)
            return
        }
        // The pet's body is a lump of slime (`SlimeBody`); `--jelly` brings back the older spring grid
        // (`JellyField`), for comparing.
        PetScene.defaultUsesSlime = !ProcessInfo.processInfo.arguments.contains("--jelly")
        do {
            let pet = try PetWindowController(character: character, preferences: preferences)
            pet.onDoubleClick = { [weak self] in self?.care(.play) }
            pet.onSound = { [weak self] sound in self?.play(sound) }
            pet.onHandled = { [weak self] handling in self?.handled(handling) }
            pet.menuProvider = { [weak self] in
                let menu = NSMenu(title: "DesktopPet")
                self?.populate(menu)
                return menu
            }
            petController = pet
            pet.show()
            // Pulls the pet back on screen if its saved position is no longer visible.
            pet.reconcileAfterScreenChange()
            // `--at x y` puts it there for this launch, e.g. to film two side by side.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "--at"), index + 2 < arguments.count,
               let x = Double(arguments[index + 1]), let y = Double(arguments[index + 2]) {
                pet.moveHome(to: NSPoint(x: x, y: y))
            }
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
        // The sounds are loaded once the launch is over, off the main thread, so that the first poke
        // does not wait for the audio system to start.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.warmUpSounds() }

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

        // `--record <dir> [seconds]` saves what the pet's window shows, 30 times a second, with where the
        // window is, for filming how it moves without taking pictures of the screen.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--record"),
           index + 1 < ProcessInfo.processInfo.arguments.count, let pet = petController {
            let arguments = ProcessInfo.processInfo.arguments
            let seconds = index + 2 < arguments.count ? Double(arguments[index + 2]) ?? 36 : 36
            FrameRecorder.start(pet: pet, into: URL(fileURLWithPath: arguments[index + 1]), seconds: seconds)
        }
        // `--demo carry` lifts the pet, slides it sideways and drops it, to see how being carried looks.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo"),
           index + 1 < ProcessInfo.processInfo.arguments.count,
           ProcessInfo.processInfo.arguments[index + 1] == "carry" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.petController?.demoCarry() }
        }
        // `--demo pet` strokes it with a make-believe pointer; `--demo fidget` has it stretch, then look
        // about; `--demo throw`, `--demo poke` and `--demo moods` throw it, poke it until it is cross,
        // and take it through the moods' shapes.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo"),
           index + 1 < ProcessInfo.processInfo.arguments.count {
            switch ProcessInfo.processInfo.arguments[index + 1] {
            case "pet":
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.petController?.demoPetting() }
            case "throw":
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.petController?.demoThrow() }
            case "poke":
                for index in 0..<PetWindowController.pokesToAnnoy {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(index) * 0.3) { [weak self] in
                        guard let pet = self?.petController else { return }
                        pet.spriteView.onPress?(CGPoint(x: pet.window.frame.width / 2, y: pet.window.frame.height * 0.35))
                    }
                }
            case "moods":
                for (index, mood) in [PetVisualState.hungry, .bored, .sleepy, .idle].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(index) * 1.6) { [weak self] in
                        self?.petController?.setRestingState(mood)
                    }
                }
            case "yawn":
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.petController?.playReaction(.yawning, duration: 1.6)
                }
            case "roam":
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.petController?.demoRoam() }
            case "tour":
                // One of everything, on a fixed timetable, so that two pets launched together can be
                // filmed side by side doing the same things.
                petController?.setRoamingPaused(true)
                let steps: [(TimeInterval, @MainActor (PetWindowController) -> Void)] = [
                    (1.5, { $0.spriteView.onPress?(CGPoint(x: $0.window.frame.width / 2, y: $0.window.frame.height * 0.4)) }),
                    (3.5, { $0.spriteView.onPress?(CGPoint(x: $0.window.frame.width * 0.38, y: $0.window.frame.height * 0.5)) }),
                    (5.5, { $0.demoCarry() }),
                    (10, { $0.demoRoam() }),
                    (19, { $0.scene.stretch() }),
                    (22.5, { $0.playReaction(.happy, duration: 1.6) }),
                    (25.5, { $0.scene.lookAround() }),
                    (29, { $0.demoThrow() }),
                ]
                for (time, step) in steps {
                    DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
                        guard let pet = self?.petController else { return }
                        step(pet)
                    }
                }
            case "fidget":
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.petController?.scene.stretch() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.petController?.scene.lookAround() }
            default:
                break
            }
        }

        // `--demo refraction` draws the pet as glass over a test pattern instead of the screen, so
        // that the glass can be looked at without recording anyone's screen.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo"),
           index + 1 < ProcessInfo.processInfo.arguments.count,
           ProcessInfo.processInfo.arguments[index + 1] == "refraction" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.petController?.showPatternThroughGlass() }
        }

        // `--system-glass [regular]` draws the glass the system's own way, which takes in what is behind
        // the window itself and so reads nothing from the screen: for this launch only. Its clear
        // glass, unless "regular" follows. `--system-glass-tint 0.3` sets how much of its colour it takes.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--system-glass"), let pet = petController {
            pet.systemGlassIsClear = ProcessInfo.processInfo.arguments.dropFirst(index + 1).first != "regular"
            if let tint = ProcessInfo.processInfo.arguments.firstIndex(of: "--system-glass-tint"),
               tint + 1 < ProcessInfo.processInfo.arguments.count,
               let amount = Double(ProcessInfo.processInfo.arguments[tint + 1]).map(CGFloat.init) {
                pet.systemGlassTintAmount = amount
            }
            // `--system-glass-rim 0.13` has only a rim of glass that wide, as a share of the body's height;
            // `--system-glass-wash 0.3` is how much of its colour is washed over the clear middle;
            // `--system-glass-light` draws the glass as in daylight.
            if let rim = ProcessInfo.processInfo.arguments.firstIndex(of: "--system-glass-rim"),
               rim + 1 < ProcessInfo.processInfo.arguments.count, let width = Double(ProcessInfo.processInfo.arguments[rim + 1]).map(CGFloat.init) {
                pet.systemGlassRim = width
            }
            if let wash = ProcessInfo.processInfo.arguments.firstIndex(of: "--system-glass-wash"),
               wash + 1 < ProcessInfo.processInfo.arguments.count, let amount = Double(ProcessInfo.processInfo.arguments[wash + 1]) {
                pet.systemGlassWash = amount
            }
            pet.systemGlassLight = ProcessInfo.processInfo.arguments.contains("--system-glass-light")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak pet] in pet?.setGlassStyle(.system) }
        }

        // `--screen-glass` draws the glass from a picture of the screen, as it was before the window
        // server's glass, for comparing the two.
        if ProcessInfo.processInfo.arguments.contains("--screen-glass"), let pet = petController {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak pet] in pet?.setGlassStyle(.lens) }
        }

        // `--refraction` draws it as glass for this launch only, without keeping the setting.
        if ProcessInfo.processInfo.arguments.contains("--refraction") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.petController?.tryRefraction() }
        }

        // `--say <text> [seconds]` has the pet say that, shortly after launch, to see the bubble.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--say"),
           index + 1 < ProcessInfo.processInfo.arguments.count {
            let message = ProcessInfo.processInfo.arguments[index + 1]
            let seconds = ProcessInfo.processInfo.arguments.dropFirst(index + 2).first.flatMap { Double($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.petController?.say(message, for: seconds) }
        }

        // `--glass-photo out.png` draws the pet over the test pattern into a picture, for looking at
        // the glass on a screen that cannot be captured, and quits.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--glass-photo"),
           index + 1 < ProcessInfo.processInfo.arguments.count {
            let path = ProcessInfo.processInfo.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.petController?.writeGlassPhoto(to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            }
        }

        // `--glass-strength 1.5` and `--glass-tint 0.3` set how strong the glass is, for tuning its look.
        if let pet = petController {
            for (flag, set) in [
                ("--glass-strength", { (pet: PetWindowController, value: Float) in pet.glassLook.strength = value }),
                ("--glass-tint", { (pet: PetWindowController, value: Float) in pet.glassLook.tintAmount = value }),
            ] {
                if let index = ProcessInfo.processInfo.arguments.firstIndex(of: flag),
                   index + 1 < ProcessInfo.processInfo.arguments.count, let value = Float(ProcessInfo.processInfo.arguments[index + 1]) {
                    set(pet, value)
                }
            }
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
        petController?.say(speech.thanks(for: action))
    }

    /// Answers being petted or shaken: being petted does it good, being shaken leaves it dizzy.
    private func handled(_ handling: PetWindowController.Handling) {
        switch handling {
        case .petted:
            habitEngine?.pet()
            play(.happy)
            if let line = speech.petted() { petController?.say(line) }
        case .dizzied:
            petController?.say(speech.dizzy())
        case .annoyed:
            if let line = speech.annoyed() { petController?.say(line) }
        case .dozedOff:
            if let line = speech.dozingOff() { petController?.say(line) }
        }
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
        // It says so when it turns hungry, sleepy or low, and again when it is alright once more.
        if let remark = speech.remark(on: state) { petController?.say(remark) }
    }

    func habitEngine(_ engine: HabitEngine, shouldNotifyFor habit: Habit, state: PetState) {
        // Nothing can create habits yet, so this only comes of habits made some other way.
        petController?.say(speech.reminder(for: habit))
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
        let refraction = item("折射身后的画面", action: #selector(toggleRefraction))
        refraction.state = preferences.refractionEnabled ? .on : .off
        menu.addItem(refraction)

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

    @objc private func toggleRefraction() {
        preferences.refractionEnabled.toggle()
    }

    // MARK: - Preferences handled here

    private func warmUpSounds() {
        if preferences.soundEnabled { PetSoundPlayer.warmUp() }
    }

    private func preferenceChanged(_ key: PetPreferences.Key) {
        if key == .soundEnabled { warmUpSounds() }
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
        presentSettings(page: page)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Opens the settings panel, on the given page if it has to be made.
    func presentSettings(page: Int = 0) {
        if settingsWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 740),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "DesktopPet 设置"
            // The window object outlives its closing: the delegate is what lets it go.
            window.isReleasedWhenClosed = false
            window.delegate = self
            // Tall enough for the longest page; it can be made larger, but not smaller than this.
            window.contentMinSize = NSSize(width: 520, height: 640)
            window.center()
            window.contentView = NSHostingView(rootView: SettingsView(viewModel: settingsViewModel, initialPage: page))
            settingsWindowController = NSWindowController(window: window)
        }
        settingsViewModel.reloadCharacters()
        settingsWindowController?.showWindow(nil)
    }

    /// The settings panel was closed: its views are let go of. They are made again, on the page
    /// asked for, the next time it is opened.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindowController?.window else { return }
        settingsWindowController = nil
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
