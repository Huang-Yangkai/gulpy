import Cocoa
import QuickLookThumbnailing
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
    private let stomach = Stomach(root: AppPaths.stomach)
    /// Asked for at launch (`--digest`), in place of the setting.
    private var digestionOverride: TimeInterval?
    /// Looks whether anything is digested, while there is something in the stomach.
    private var digestionTimer: Timer?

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
            pet.onFilesOffered = { [weak self] files in self?.wouldEat(files) ?? false }
            pet.hasRoomForFiles = { [weak self] in (self?.stomach.meals.count ?? 0) < Stomach.capacity }
            pet.onFilesDropped = { [weak self] files, point in self?.eat(files, at: point) ?? false }
            pet.menuProvider = { [weak self] in
                let menu = NSMenu(title: "Gulpy")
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

        resumeDigestion()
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

        // Handy while working on the panel: `open -a Gulpy --args --settings [page]`
        // opens it at launch, optionally on a given page (see `SettingsView.Page`).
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

        // `--digest 20` has files digested in that many seconds, and `--demo eat <file>…` feeds it those.
        // They are the real files: they do end up in the Trash.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--digest"),
           let seconds = ProcessInfo.processInfo.arguments.dropFirst(index + 1).first.flatMap({ Double($0) }) {
            digestionOverride = seconds
        }
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo"),
           ProcessInfo.processInfo.arguments.dropFirst(index + 1).first == "eat" {
            let files = ProcessInfo.processInfo.arguments.dropFirst(index + 2).prefix { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let pet = self?.petController, pet.spriteView.onFilesOver?(files) == true else { return }
                let point = CGPoint(x: pet.window.frame.width * 0.62, y: pet.window.frame.height * 0.6)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { _ = pet.spriteView.onFilesDropped?(files, point) }
                // `--shake`: then it is swung about, and spits the first one out again.
                guard ProcessInfo.processInfo.arguments.contains("--shake") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { pet.demoCarry() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                    guard let self, let meal = self.stomach.meals.first else { return }
                    let item = NSMenuItem()
                    item.representedObject = meal.id
                    self.spitOut(item)
                }
            }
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

    // MARK: - Eating files

    /// Whether the pet would eat any of these. If not, it says why.
    private func wouldEat(_ files: [URL]) -> Bool {
        readStomachSettings()
        let refusals = files.map { stomach.refusal(for: $0) }
        if refusals.contains(nil) { return true }
        if let refusal = refusals.compactMap({ $0 }).first { petController?.say(speech.refuses(refusal)) }
        return false
    }

    /// Eats as many of the files as it will and has room for. Until they are digested it keeps
    /// them (see `Stomach`).
    private func eat(_ files: [URL], at point: CGPoint) -> Bool {
        readStomachSettings()
        var meals: [Stomach.Meal] = [], refusals: [Stomach.Refusal] = []
        for file in files {
            switch stomach.eat(file) {
            case .success(let meal): meals.append(meal)
            case .failure(let refusal): refusals.append(refusal)
            }
        }
        guard !meals.isEmpty, let pet = petController else { return false }
        pet.swallow(meals.map {
            .init(id: $0.id, picture: Belly.square(NSWorkspace.shared.icon(forFile: $0.current.path)), eatenAt: $0.eatenAt, duration: $0.duration)
        }, at: point)
        meals.forEach(loadThumbnail)
        habitEngine?.feed()
        let names = meals.map(\.name)
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(meals.count) * Belly.gap + 0.5) { [weak self] in
            guard let self else { return }
            // Something it would not touch is worth more words than being full.
            let line = refusals.first { $0 != .full }.map(self.speech.refuses) ?? self.speech.ate(names, leftOver: refusals.count)
            self.petController?.say(line)
        }
        watchDigestion()
        settingsViewModel.meals = stomach.meals
        return true
    }

    /// What was in its stomach when the app last stopped is still there.
    private func resumeDigestion() {
        guard let pet = petController else { return }
        let meals = stomach.resume()
        guard !meals.isEmpty else { return }
        for meal in meals {
            pet.scene.hold(id: meal.id, picture: Belly.square(NSWorkspace.shared.icon(forFile: meal.current.path)),
                           eatenAt: meal.eatenAt, duration: meal.duration)
        }
        meals.forEach(loadThumbnail)
        settingsViewModel.meals = meals
        watchDigestion()
    }

    private func readStomachSettings() {
        stomach.digestionTime = digestionOverride ?? preferences.digestionTime
        // Without a folder there is still somewhere meant for it: it then refuses, and says why.
        stomach.destination = preferences.digestedToFolder
            ? .folder(URL(fileURLWithPath: preferences.digestedFolderPath ?? "/dev/null")) : .trash
    }

    /// Shows what is in the file rather than its plain icon, where the system can.
    private func loadThumbnail(for meal: Stomach.Meal) {
        let request = QLThumbnailGenerator.Request(fileAt: meal.current, size: CGSize(width: 96, height: 96), scale: 2,
                                                   representationTypes: .thumbnail)
        request.iconMode = true
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            guard let image = thumbnail?.nsImage else { return }
            Task { @MainActor in
                if let picture = Belly.square(image) { self?.petController?.scene.belly.setPicture(picture, for: meal.id) }
            }
        }
    }

    private func watchDigestion() {
        guard digestionTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.digest() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        digestionTimer = timer
    }

    private func digest() async {
        readStomachSettings()
        for outcome in await stomach.digest() {
            if case .digested(let meal, let destination) = outcome {
                petController?.finishDigesting(meal.id, sent: destination != .trash)
            } else {
                petController?.spitOut(outcome.meal.id)
            }
            petController?.say(speech.digested(outcome))
        }
        endDigestionIfEmpty()
    }

    private func endDigestionIfEmpty() {
        settingsViewModel.meals = stomach.meals
        guard stomach.isEmpty else { return }
        digestionTimer?.invalidate()
        digestionTimer = nil
    }

    /// Spits out the file the menu item stands for, or all of them.
    @objc private func spitOut(_ sender: NSMenuItem) {
        letOut((sender.representedObject as? UUID).map { [$0] } ?? stomach.meals.map(\.id))
    }

    private func letOut(_ wanted: [UUID]) {
        guard !wanted.isEmpty else { return }
        let files = wanted.compactMap { stomach.spitOut($0) }
        for file in files { petController?.spitOut(file.meal.id) }
        petController?.say(speech.spatOut(files))
        endDigestionIfEmpty()
    }

    /// What is in its stomach, to be had back.
    private func addStomach(to menu: NSMenu) {
        func spitOutItem(_ title: String, _ meal: Stomach.Meal?) -> NSMenuItem {
            let option = item(title, action: #selector(spitOut(_:)))
            option.representedObject = meal?.id
            return option
        }
        guard let first = stomach.meals.first else { return }
        if stomach.meals.count == 1 {
            menu.addItem(spitOutItem("吐出「\(PetSpeech.short(first.name))」", first))
        } else {
            let names = stomach.meals.map { spitOutItem(PetSpeech.short($0.name, to: 24), $0) }
            menu.addItem(submenu("吐出来", [spitOutItem("全部", nil), .separator()] + names))
        }
        menu.addItem(.separator())
    }

    private func play(_ sound: PetSound) {
        guard preferences.soundEnabled else { return }
        PetSoundPlayer.play(sound, volume: preferences.soundVolume)
    }

    @objc private func feedPet() { care(.feed) }
    @objc private func playWithPet() { care(.play) }
    @objc private func putPetToSleep() { care(.sleep) }
    @objc private func groomPet() { care(.groom) }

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
        let menu = NSMenu(title: "Gulpy")
        menu.delegate = self
        statusItem?.menu = menu
    }

    /// Rebuilds the status menu each time it opens, so nothing in it is ever stale.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items { menu.removeItem(item) }
        populate(menu)
    }

    /// Only what is done to the pet itself; how it looks and behaves is in the settings.
    func populate(_ menu: NSMenu) {
        menu.autoenablesItems = false
        addStomach(to: menu)
        menu.addItem(submenu("照顾", [
            item("喂食", action: #selector(feedPet)), item("玩耍", action: #selector(playWithPet)),
            item("哄睡", action: #selector(putPetToSleep)), item("护理", action: #selector(groomPet)),
        ]))
        menu.addItem(item("设置…", action: #selector(openSettingsFromMenu), key: ","))
        menu.addItem(.separator())
        let isShown = petController?.window.isVisible ?? true
        menu.addItem(item(isShown ? "隐藏" : "显示", action: isShown ? #selector(hidePet) : #selector(showPet)))
        menu.addItem(item("退出", action: #selector(terminate), key: "q"))
    }

    @objc private func openSettingsFromMenu() { openSettings() }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        for option in items { menu.addItem(option) }
        item.submenu = menu
        return item
    }

    private func item(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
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
        settingsViewModel.onSpitOut = { [weak self] id in self?.letOut([id]) }
        settingsViewModel.onCare = { [weak self] action in
            self?.care(action)
        }
    }

    func openSettings(page: Int = 0) {
        presentSettings(page: page)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Opens the settings panel, on the given page if it has to be made.
    func presentSettings(page: Int = 0) {
        if settingsWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: 540),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Gulpy 设置"
            // The page's own title stands in its place.
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            // The window object outlives its closing: the delegate is what lets it go.
            window.isReleasedWhenClosed = false
            window.delegate = self
            // Tall enough for the pages as they usually are; the longer ones scroll.
            window.contentMinSize = NSSize(width: 660, height: 480)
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
        alert.messageText = "Gulpy"
        alert.informativeText = message
        alert.addButton(withTitle: "知道了")
        alert.runModal()
    }
}
