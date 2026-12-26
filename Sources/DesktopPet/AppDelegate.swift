import Cocoa
import QuickLookThumbnailing
import ServiceManagement
import SpriteKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, HabitEngineDelegate, NSWindowDelegate {
    private let characterStore = CharacterStore()
    /// The first slime's, which hold what all of them share.
    private var preferences: PetPreferences { roster.first.preferences }
    /// Behind the settings window. Made the first time it is wanted, so that starting the pet does
    /// not pay for it, unless a test brings its own.
    private let givenSettingsViewModel: SettingsViewModel?
    private lazy var settingsViewModel = {
        let model = givenSettingsViewModel ?? SettingsViewModel()
        model.roster = roster
        model.keepsakes = keepsakes
        model.pocket = pocket
        return model
    }()
    let roster: SlimeRoster
    private let keepsakes: Keepsakes
    let pocket: Pocket
    /// Puts text on the clipboard. Tests bring their own.
    var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// The first slime's, or while that one is put away the next one's: it speaks for all of them.
    private var petController: PetWindowController? { roster.first.pet ?? roster.slimes.lazy.compactMap(\.pet).first }
    private var settingsWindowController: NSWindowController?
    /// The settings window, while there is one.
    var settingsWindow: NSWindow? { settingsWindowController?.window }

    init(settingsViewModel: SettingsViewModel? = nil, roster: SlimeRoster? = nil, keepsakes: Keepsakes? = nil, pocket: Pocket? = nil) {
        self.pocket = pocket ?? Pocket(store: AppPaths.pocket)
        self.keepsakes = keepsakes ?? Keepsakes(file: AppPaths.keepsakes)
        self.roster = roster ?? SlimeRoster(preferences: .shared, defaults: .standard, stomachs: AppPaths.stomach)
        givenSettingsViewModel = settingsViewModel
        super.init()
    }
    /// Watches the downloads folder, while it is asked to.
    private var downloads: DownloadWatcher?
    private var arrivals = NewArrivals()
    private var askTimer: Timer?
    /// How the Mac is doing, while they are to feel it.
    private var sense: MacSense?
    private var feelings = MacFeelings()
    private var statusItem: NSStatusItem?
    private var habitEngine: HabitEngine?
    private let speech = PetSpeech()
    /// What the slimes do with each other.
    private(set) lazy var company = {
        let company = Company()
        company.pets = { [weak self] in self?.roster.slimes.compactMap(\.pet) ?? [] }
        company.line = { [weak self] in self?.speech.inCompany($0) }
        return company
    }()
    /// Asked for at launch (`--digest`), in place of the setting.
    private var digestionOverride: TimeInterval?
    /// Looks whether anything is digested, while there is something in a stomach.
    private var digestionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard characterStore.active != nil else {
            showError("无法加载内置角色，请重新构建应用。")
            NSApp.terminate(nil)
            return
        }
        // The pet's body is a lump of slime (`SlimeBody`); `--jelly` brings back the older spring grid
        // (`JellyField`), for comparing.
        PetScene.defaultUsesSlime = !ProcessInfo.processInfo.arguments.contains("--jelly")
        do {
            for slime in roster.slimes where !slime.preferences.isAway { try bringUp(slime) }
            tellApart()
            // `--at x y` puts it there for this launch, e.g. to film two side by side.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "--at"), index + 2 < arguments.count,
               let x = Double(arguments[index + 1]), let y = Double(arguments[index + 2]) {
                petController?.moveHome(to: NSPoint(x: x, y: y))
            }
        } catch {
            showError(error.localizedDescription)
            NSApp.terminate(nil)
            return
        }

        roster.resume()
        for slime in roster.slimes { fillBelly(of: slime) }
        if roster.slimes.contains(where: { !$0.stomach.isEmpty }) { watchDigestion() }
        if roster.slimes.contains(where: { $0.preferences.job == .read }) { TextReader.prepare() }
        startHabitEngine(with: ProfileStore.shared.fetchActive() ?? PetProfile(name: "咪咪"))
        setupStatusItem()
        wireSettings()

        // Settle the "launch at login" switch before reacting to it, so that correcting a stale
        // value does not look like the user flipping it.
        syncLaunchAtLogin()
        preferences.observe { [weak self] key in self?.preferenceChanged(key) }
        watchDownloads()
        feelTheMac()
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
            case "drop":
                // Thrown from high up: with a fixed ground it comes down on it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.petController?.demoThrow(from: 300) }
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
            case "visit":
                // `--demo visit greet|tussle|nap|beg`: the second goes to see the first.
                let what = ProcessInfo.processInfo.arguments.dropFirst(index + 2).first ?? "greet"
                let encounter = Company.Encounter.allCases.first { "\($0)" == what } ?? .greet
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self, self.roster.slimes.count > 1, let guest = self.roster.slimes[1].pet, let host = self.petController else { return }
                    print("visit:", self.company.visit(guest, host, for: encounter))
                }
            case "climb":
                // Up onto a window as soon as there is one within reach.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.petController?.climber.climb(within: 700) { print("climb:", $0) }
                }
            case "answer":
                // `--demo answer 1`: the question about a download is answered by itself, after a while.
                let which = ProcessInfo.processInfo.arguments.dropFirst(index + 2).first.flatMap { Int($0) } ?? 0
                Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let pet = self?.roster.slimes.compactMap(\.pet).first(where: \.isAsking) else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { pet.answer(which) }
                    }
                }
            case "note":
                // It is given a link to remember.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self, let pet = self.petController else { return }
                    _ = self.take(.text("https://example.com", title: "一个链接"), at: CGPoint(x: pet.window.frame.width * 0.62, y: pet.window.frame.height * 0.6), self.roster.first)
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
                // `--which 2`: the second of the slimes.
                let which = ProcessInfo.processInfo.arguments.firstIndex(of: "--which")
                    .flatMap { ProcessInfo.processInfo.arguments.dropFirst($0 + 1).first.flatMap { Int($0) } } ?? 1
                guard let self, self.roster.slimes.indices.contains(which - 1), let pet = self.roster.slimes[which - 1].pet,
                      pet.spriteView.onFilesOver?(files) == true else { return }
                let point = CGPoint(x: pet.window.frame.width * 0.62, y: pet.window.frame.height * 0.6)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { _ = pet.spriteView.onFilesDropped?(files, point) }
                // `--shake`: then it is swung about, and spits the first one out again.
                guard ProcessInfo.processInfo.arguments.contains("--shake") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { pet.demoCarry() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                    guard let meal = self.roster.first.stomach.meals.first else { return }
                    self.letOut([meal.id])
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
            if let which = ProcessInfo.processInfo.arguments.firstIndex(of: "--which"),
               let number = ProcessInfo.processInfo.arguments.dropFirst(which + 1).first.flatMap({ Int($0) }),
               roster.slimes.indices.contains(number - 1) {
                settingsViewModel.chosenID = roster.slimes[number - 1].id
            }
            openSettings(page: page)
        }
    }

    // MARK: - Pet

    /// Applies one care action and lets the slime react, or all of them if it is meant for none in
    /// particular. Their needs they share.
    private func care(_ action: CareAction, for slime: Slime? = nil) {
        guard let engine = habitEngine else { return }
        switch action {
        case .feed: engine.feed()
        case .play: engine.play()
        case .sleep: engine.putToSleep()
        case .groom: engine.care()
        }
        play(action == .sleep ? .sleep : .happy)
        let reaction = action.reaction
        for pet in (slime.map { [$0] } ?? roster.slimes).compactMap(\.pet) {
            pet.playReaction(reaction.state, duration: reaction.duration, effect: action.effect)
        }
        (slime?.pet ?? petController)?.say(speech.thanks(for: action))
    }

    /// Answers being petted or shaken: being petted does it good, being shaken leaves it dizzy.
    private func handled(_ handling: PetWindowController.Handling, _ slime: Slime) {
        switch handling {
        case .petted:
            habitEngine?.pet()
            play(.happy)
            if let line = speech.petted() { slime.pet?.say(line) }
        case .dizzied:
            slime.pet?.say(speech.dizzy())
        case .annoyed:
            if let line = speech.annoyed() { slime.pet?.say(line) }
        case .dozedOff:
            if let line = speech.dozingOff() { slime.pet?.say(line) }
        }
    }

    // MARK: - Slimes

    /// Puts a slime on the desktop.
    private func bringUp(_ slime: Slime) throws {
        guard let character = characterStore.active else { throw PetPackageError.missingManifest }
        let pet = try PetWindowController(character: character, preferences: slime.preferences)
        pet.onDoubleClick = { [weak self, weak slime] in self?.care(.play, for: slime) }
        pet.onSound = { [weak self] sound in self?.play(sound) }
        pet.onSeeksCompany = { [weak self, weak pet] in pet.flatMap { self?.company.seek($0) } ?? false }
        pet.climber.taken = { [weak self, weak pet] in
            self?.company.pets().filter { $0 !== pet && $0.isOut }.map { $0.climber.landing ?? $0.bodyFrame } ?? []
        }
        pet.climber.onFall = { [weak self, weak pet] in
            guard let line = self?.speech.falling() else { return }
            // Once it is down: a bubble does not go along with it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { pet?.say(line) }
        }
        pet.bumper.everyone = { [weak self] in self?.company.pets() ?? [] }
        pet.crowd = { [weak self] in self?.company.pets().filter(\.isOut).count ?? 1 }
        pet.nearestPet = { [weak self] point in self?.company.nearest(to: point) }
        pet.onHandled = { [weak self, weak slime] handling in slime.map { self?.handled(handling, $0) } }
        pet.onFilesOffered = { [weak self, weak slime] files in slime.flatMap { self?.wouldEat(files, $0) } ?? false }
        pet.hasRoomForFiles = { [weak self, weak slime] in
            guard let self, let slime else { return false }
            return ![.trash, .hold].contains(slime.preferences.job) || self.hasRoom(slime)
        }
        pet.onPulled = { [weak self, weak slime] id in
            guard let self else { return [] }
            let files = self.pocket.files(in: id)
            if files.isEmpty {
                self.pocket.letGo([id])
                slime?.pet?.scene.belly.finish(id)
                slime?.pet?.say(self.speech.lostHold())
            }
            return files
        }
        pet.onPullEnded = { [weak self] id, taken in
            // Taken or copied, it has done its part; the files are wherever they were put.
            if taken { self?.pocket.letGo([id]) }
        }
        pet.onFilesDropped = { [weak self, weak slime, weak pet] files, point in
            guard let self, let slime, self.eat(files, at: point, slime) else { return false }
            if let pet { self.company.fed(pet) }
            return true
        }
        pet.onScrapOffered = { [weak self, weak slime] scrap in slime.flatMap { self?.wouldTake(scrap, $0) } ?? false }
        pet.onScrapFed = { [weak self, weak slime] scrap, point in slime.flatMap { self?.take(scrap, at: point, $0) } ?? false }
        pet.menuProvider = { [weak self, weak slime] in
            let menu = NSMenu(title: "Gulpy")
            self?.populate(menu, for: slime)
            return menu
        }
        slime.pet = pet
        pet.show()
        // Pulls the pet back on screen if its saved position is no longer visible.
        pet.reconcileAfterScreenChange()
        if let mood = habitEngine?.currentState.mood { pet.setRestingState(PetVisualState.resting(for: mood)) }
        showFeelings(on: slime)
    }

    /// How much colour the glass has of its own while there are several slimes: enough to tell them
    /// apart over a dark desktop. One by itself is clear glass.
    static let washAmongOthers: Float = 0.42

    private func tellApart() {
        for slime in roster.slimes { slime.pet?.glassLook.wash = roster.slimes.count > 1 ? Self.washAmongOthers : 0 }
    }

    /// Has another slime come along, next to the ones there are.
    @discardableResult
    func addSlime() -> Slime? {
        let slime = roster.add()
        do {
            try bringUp(slime)
        } catch {
            roster.remove(slime)
            showError(error.localizedDescription)
            return nil
        }
        // If all were hidden, those that were out before come out as well (see `SlimeRoster.add`).
        arrange()
        if let pet = slime.pet {
            pet.moveHome(to: Self.freeSpot(for: pet.window, among: roster.slimes.filter { $0 !== slime }.compactMap(\.pet?.window)))
            pet.playReaction(.happy, duration: 1.2)
            pet.say("我来啦！")
        }
        play(.happy)
        return slime
    }

    /// The nearest place beside the first slime where the new one stands clear of the others.
    private static func freeSpot(for window: PetWindow, among others: [PetWindow]) -> CGPoint {
        guard let first = others.first, let visible = (first.screen ?? NSScreen.main)?.visibleFrame else { return window.frame.origin }
        let ground = first.frame.minY + first.bodyInsets.bottom - window.bodyInsets.bottom
        let step = window.frame.width - window.bodyInsets.left - window.bodyInsets.right
        let around = 1...max(Int(visible.width / step) + 1, 1)
        let low = visible.minX + step / 2, high = visible.maxX - step / 2, middle = first.frame.midX
        let places: [CGFloat] = around.flatMap { number -> [CGFloat] in
            let away = step * 1.15 * CGFloat(number)
            return [middle + away, middle - away]
        }.filter { $0 >= low && $0 <= high }
        let near = others.filter { abs($0.frame.midY - ground) <= window.frame.height * 1.5 }
        /// How far the closest of them is from there.
        func room(_ middle: CGFloat) -> CGFloat { near.map { abs($0.frame.midX - middle) }.min() ?? .infinity }
        // With none left, where it is least crowded.
        let free = places.first { room($0) >= step }
            ?? stride(from: low, through: high, by: 8).max { room($0) < room($1) }
        return CGPoint(x: (free ?? first.frame.midX) - window.frame.width / 2, y: ground)
    }

    /// Lets a slime go. What it has eaten it gives back first; if it cannot, it stays.
    func removeSlime(_ slime: Slime) {
        guard !slime.isFirst else { return }
        letOut(slime.stomach.meals.map(\.id))
        guard slime.stomach.isEmpty else {
            showError("它肚子里还有文件放不回去，所以先不能送走。")
            return
        }
        pocket.letGo(pocket.bundles(of: slime.id).map(\.id))
        slime.pet?.dismiss()
        slime.pet = nil
        let firstWasAway = roster.first.preferences.isAway
        roster.remove(slime)
        // If it was the only one out, the first comes in its place.
        if firstWasAway { bringBack([roster.first]) } else { arrange() }
    }

    // MARK: - Putting slimes away

    /// Brings the desktop in line with who is to be out. One that is put away is taken down altogether,
    /// and so costs nothing; what is its own stays in its settings, its stomach and the pocket.
    private func arrange() {
        for slime in roster.slimes {
            if slime.preferences.isAway {
                slime.pet?.dismiss()
                slime.pet = nil
                continue
            }
            guard let pet = slime.pet, pet.isOut == roster.areHidden else { continue }
            if roster.areHidden { pet.hide() } else { pet.show() }
        }
        tellApart()
    }

    /// Puts those on the desktop again that are out and were put away before.
    private func bringBack(_ slimes: [Slime]) {
        for slime in slimes where slime.pet == nil && !slime.preferences.isAway {
            do {
                try bringUp(slime)
                fillBelly(of: slime)
            } catch {
                showError(error.localizedDescription)
            }
        }
        arrange()
    }

    /// Has a slime come back to the desktop, just as it was, or puts it away until it is called.
    func setOut(_ isOut: Bool, _ slime: Slime) {
        guard isOut != roster.isOut(slime) else { return }
        guard isOut else {
            roster.putAway(slime)
            return arrange()
        }
        roster.callOut(slime)
        bringBack([slime])
        slime.pet?.playReaction(.happy, duration: 1.2)
        slime.pet?.say("我回来啦！")
        play(.happy)
    }

    func keepOnly(_ slime: Slime) {
        roster.keepOnly(slime)
        bringBack([slime])
    }

    func callAllOut() {
        roster.callAllOut()
        bringBack(roster.slimes)
    }

    private func name(of slime: Slime) -> String { slime.preferences.name ?? characterStore.active?.manifest.displayName ?? "Gulpy" }

    /// Once the menu is gone: it may have come up from the very slime that is put away.
    private func afterMenu(_ sender: NSMenuItem, _ action: @escaping @MainActor (Slime) -> Void) {
        guard let slime = slime(of: sender) else { return }
        DispatchQueue.main.async { action(slime) }
    }
    @objc private func toggleSlime(_ sender: NSMenuItem) { afterMenu(sender) { [weak self] in self?.setOut(sender.state != .on, $0) } }
    @objc private func putSlimeAway(_ sender: NSMenuItem) { afterMenu(sender) { [weak self] in self?.setOut(false, $0) } }
    @objc private func keepOnlySlime(_ sender: NSMenuItem) { afterMenu(sender) { [weak self] in self?.keepOnly($0) } }
    @objc private func callAllSlimesOut() { callAllOut() }

    /// Who is out: from a slime's own menu it can be put away, or all but it. With only one there is
    /// nothing to choose.
    private func addWhoIsOut(to menu: NSMenu, _ slime: Slime?) {
        func option(_ title: String, _ slime: Slime, _ action: Selector) -> NSMenuItem {
            let option = item(title, action: action)
            option.representedObject = slime.id
            return option
        }
        let isAmongOthers = roster.slimes.count > 1, out = roster.out
        if isAmongOthers {
            let everyone = roster.slimes.map { slime in
                let one = option(PetSpeech.short(name(of: slime), to: 24), slime, #selector(toggleSlime(_:)))
                one.state = roster.isOut(slime) ? .on : .off
                return one
            }
            let all = item("全部叫出来", action: #selector(callAllSlimesOut))
            all.isEnabled = out.count < roster.slimes.count
            menu.addItem(submenu("显示哪些", everyone + [.separator(), all]))
        }
        if let slime, isAmongOthers {
            let name = PetSpeech.short(name(of: slime), to: 24)
            if out.count > 1 { menu.addItem(option("只留「\(name)」", slime, #selector(keepOnlySlime(_:)))) }
            menu.addItem(option("隐藏「\(name)」", slime, #selector(putSlimeAway(_:))))
        } else if roster.areHidden {
            menu.addItem(item("显示", action: #selector(showPet)))
        } else {
            menu.addItem(item(out.count > 1 ? "全部隐藏" : "隐藏", action: #selector(hidePet)))
        }
    }

    // MARK: - Eating files

    /// Whether the slime would eat any of these. If not, it says why.
    private func wouldEat(_ files: [URL], _ slime: Slime) -> Bool {
        readStomachSettings(of: slime)
        let refusals = files.map { refusal(for: $0, slime) }
        if refusals.contains(nil) { return true }
        if let refusal = refusals.compactMap({ $0 }).first { slime.pet?.say(speech.refuses(refusal)) }
        return false
    }

    /// Whether another thing fits in: what it digests and what it holds share the one belly.
    private func hasRoom(_ slime: Slime) -> Bool {
        slime.stomach.meals.count + pocket.bundles(of: slime.id).count < Stomach.capacity
    }

    private func refusal(for file: URL, _ slime: Slime) -> Stomach.Refusal? {
        switch slime.preferences.job {
        case .trash: if !hasRoom(slime) { return .full }
        case .folder: break
        case .hold:
            if !FileManager.default.fileExists(atPath: file.path) { return .missing }
            if pocket.holds(file, for: slime.id) { return .alreadyHeld }
            return hasRoom(slime) ? nil : .handsFull
        case .read, .pack:
            // These are only looked at: there is nothing to be afraid of but their not being there.
            if !FileManager.default.fileExists(atPath: file.path) { return .missing }
            if slime.preferences.job == .read { return TextReader.isPicture(file) ? nil : .noPicture }
            return Stomach.isPrecious(file) ? .precious : nil
        }
        // One left where it is (on another disk) could otherwise be eaten twice.
        return roster.slimes.contains { $0 !== slime && $0.stomach.holds(file) } ? .alreadyEaten : slime.stomach.refusal(for: file)
    }

    /// Eats as many of the files as it will and has room for. Until they are digested it keeps
    /// them (see `Stomach`).
    private func eat(_ files: [URL], at point: CGPoint, _ slime: Slime) -> Bool {
        readStomachSettings(of: slime)
        switch slime.preferences.job {
        case .trash: break
        case .folder:
            if case .folder(let folder, let copying) = slime.stomach.destination { return send(files, to: folder, copying: copying, at: point, slime) }
        case .read:
            let pictures = files.filter { refusal(for: $0, slime) == nil }
            guard !pictures.isEmpty else { return false }
            work(on: Self.icons(of: pictures), at: point, slime) { [weak self] in
                let data = await Task.detached { pictures.compactMap { try? Data(contentsOf: $0) } }.value
                return await self?.readOut(data)
            }
            return true
        case .pack:
            let wanted = files.filter { refusal(for: $0, slime) == nil }
            guard !wanted.isEmpty else { return false }
            work(on: Self.icons(of: wanted), at: point, slime) { [weak self] in
                if wanted.allSatisfy(Packer.isArchive) {
                    self?.downloads?.overlook(for: 15)
                    let worked: Void? = try? await Packer.unpack(wanted)
                    return self?.speech.unpacked(worked != nil)
                }
                let archive = try? await Packer.pack(wanted)
                self?.downloads?.overlook(archive.map { [$0] } ?? [])
                return self?.speech.packed(archive)
            }
            return true
        case .hold: return hold(files.filter { refusal(for: $0, slime) == nil }, at: point, slime)
        }
        return digest(files, at: point, slime)
    }

    private func digest(_ files: [URL], at point: CGPoint, _ slime: Slime) -> Bool {
        var meals: [Stomach.Meal] = [], refusals: [Stomach.Refusal] = []
        for file in files {
            if !hasRoom(slime) {
                refusals.append(.full)
                continue
            }
            if let refusal = roster.slimes.contains(where: { $0 !== slime && $0.stomach.holds(file) }) ? .alreadyEaten : slime.stomach.refusal(for: file) {
                refusals.append(refusal)
                continue
            }
            switch slime.stomach.eat(file) {
            case .success(let meal): meals.append(meal)
            case .failure(let refusal): refusals.append(refusal)
            }
        }
        guard !meals.isEmpty, let pet = slime.pet else { return false }
        pet.swallow(meals.map {
            .init(id: $0.id, picture: Belly.square(NSWorkspace.shared.icon(forFile: $0.current.path)), eatenAt: $0.eatenAt, duration: $0.duration)
        }, at: point)
        meals.forEach { loadThumbnail(for: $0, slime) }
        habitEngine?.feed()
        let names = meals.map(\.name)
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(meals.count) * Belly.gap + 0.5) { [weak self, weak slime] in
            guard let self else { return }
            // Something it would not touch is worth more words than being full.
            let line = refusals.first { $0 != .full }.map(self.speech.refuses) ?? self.speech.ate(names, leftOver: refusals.count)
            slime?.pet?.say(line)
        }
        slime.refreshMeals()
        watchDigestion()
        return true
    }

    // MARK: - Holding files

    private func hold(_ files: [URL], at point: CGPoint, _ slime: Slime) -> Bool {
        guard let pet = slime.pet, let bundle = pocket.take(files, for: slime.id) else { return false }
        let count = files.count
        let icon = Belly.square(NSWorkspace.shared.icon(forFile: files[0].path))
        pet.swallow([.init(id: bundle.id, picture: Belly.numbered(icon, count), eatenAt: Belly.kept, duration: 1)], at: point, chewing: false)
        loadThumbnail(of: files[0], for: bundle.id, count: count, slime)
        DispatchQueue.main.asyncAfter(deadline: .now() + PetWindowController.swallowingTime(1)) { [weak self, weak slime] in
            if let self { slime?.pet?.say(self.speech.holds(count)) }
        }
        return true
    }

    /// Has them hold on to these no longer.
    private func letGo(_ ids: [UUID]) {
        for slime in roster.slimes {
            let own = pocket.bundles(of: slime.id).map(\.id).filter(ids.contains)
            guard !own.isEmpty else { continue }
            for id in own { slime.pet?.spitOut(id) }
            (slime.pet ?? petController)?.say(speech.letsGo())
        }
        pocket.letGo(ids)
    }
    @objc private func letGoOf(_ sender: NSMenuItem) { letGo(sender.representedObject as? [UUID] ?? []) }

    private func addPocket(to menu: NSMenu, _ bundles: [Pocket.Bundle]) {
        func option(_ title: String, _ bundles: [Pocket.Bundle]) -> NSMenuItem {
            let option = item(title, action: #selector(letGoOf(_:)))
            option.representedObject = bundles.map(\.id)
            option.toolTip = "只是不再拿着，文件还在原来的地方"
            return option
        }
        guard let first = bundles.first else { return }
        if bundles.count == 1 {
            menu.addItem(option("放下「\(PetSpeech.short(first.name, to: 24))」", [first]))
        } else {
            menu.addItem(submenu("放下", [option("全部", bundles), .separator()] + bundles.map { option(PetSpeech.short($0.name, to: 24), [$0]) }))
        }
        menu.addItem(.separator())
    }

    private static func icons(of files: [URL]) -> [CGImage?] {
        files.prefix(Stomach.capacity).map { Belly.square(NSWorkspace.shared.icon(forFile: $0.path)) }
    }

    /// Has the slime do something with what it is fed: it goes down, is worked on meanwhile, and
    /// comes up again with what the slime has to say about it.
    private func work(on pictures: [CGImage?], at point: CGPoint, _ slime: Slime, _ job: @escaping @MainActor () async -> String?) {
        let shown = pictures.map { PetWindowController.Morsel(id: UUID(), picture: $0, eatenAt: Date(), duration: 3600) }
        slime.pet?.swallow(shown, at: point)
        habitEngine?.feed()
        let started = Date()
        let patience = Task { [weak self] in
            try await Task.sleep(for: .seconds(5))
            if let self { slime.pet?.say(self.speech.stillAtIt()) }
        }
        Task {
            let words = await job()
            patience.cancel()
            let left = PetWindowController.swallowingTime(shown.count) + 0.3 - Date().timeIntervalSince(started)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            for morsel in shown { slime.pet?.spitOut(morsel.id) }
            if let words { (slime.pet ?? petController)?.say(words) }
        }
    }

    /// Reads the writing in pictures, and has it ready to be pasted.
    private func readOut(_ pictures: [Data]) async -> String {
        let text = await TextReader.read(pictures)
        if !text.isEmpty {
            copy(text)
            keepsakes.add(text)
        }
        return speech.read(text)
    }

    // MARK: - Text, links and pictures

    /// Text and links any of them remembers; a picture only means something to one that reads.
    private func wouldTake(_ scrap: PetSpriteView.Scrap, _ slime: Slime) -> Bool {
        switch scrap {
        case .picture: return slime.preferences.job == .read
        case .text(let text, _):
            if text.count > Keepsakes.longest { slime.pet?.say(speech.tooLong()) }
            return text.count <= Keepsakes.longest && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func take(_ scrap: PetSpriteView.Scrap, at point: CGPoint, _ slime: Slime) -> Bool {
        switch scrap {
        case .picture(let data):
            work(on: [NSImage(data: data).flatMap { Belly.square($0) }], at: point, slime) { [weak self] in await self?.readOut([data]) }
        case .text(let text, let title):
            guard keepsakes.add(text, title: title) else { return false }
            let id = UUID(), isLink = title != nil || Keepsakes.isLink(text), gulp = PetWindowController.swallowingTime(1)
            // It melts away as soon as it is down: it is in its head now.
            slime.pet?.swallow([.init(id: id, picture: Self.note(isLink: isLink), eatenAt: Date().addingTimeInterval(gulp), duration: 0.8)], at: point)
            DispatchQueue.main.asyncAfter(deadline: .now() + gulp + 0.8) { [weak self, weak slime] in
                slime?.pet?.scene.belly.finish(id)
                if let self { slime?.pet?.say(self.speech.remembered(isLink: isLink)) }
            }
        }
        return true
    }

    /// A slip of paper, for something that has no picture of its own.
    private static func note(isLink: Bool) -> CGImage? {
        let image = NSImage(size: NSSize(width: 96, height: 96), flipped: false) { _ in
            NSColor(hex: "#FFF6D6")!.setFill()
            NSBezierPath(roundedRect: NSRect(x: 14, y: 8, width: 68, height: 80), xRadius: 10, yRadius: 10).fill()
            NSColor(hex: isLink ? "#4A9DF0" : "#C9A85A")!.setFill()
            for (row, width) in [48, 48, 30].enumerated() {
                NSBezierPath(roundedRect: NSRect(x: 24, y: 64 - row * 18, width: width, height: 7), xRadius: 3.5, yRadius: 3.5).fill()
            }
            return true
        }
        return Belly.square(image)
    }

    @objc private func copyKeepsake(_ sender: NSMenuItem) {
        guard let kept = keepsakes.items.first(where: { $0.id == sender.representedObject as? UUID }) else { return }
        copy(kept.text)
        petController?.say(speech.copiedAgain())
    }

    @objc private func forgetKeepsakes() { keepsakes.forgetAll() }

    /// What it remembers, to be copied again.
    private func addKeepsakes(to menu: NSMenu) {
        guard !keepsakes.items.isEmpty else { return }
        let items = keepsakes.items.prefix(10).map { kept in
            let words = (kept.title ?? kept.text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let option = item(PetSpeech.short(words, to: 28), action: #selector(copyKeepsake(_:)))
            option.representedObject = kept.id
            option.toolTip = String(kept.text.prefix(400))
            return option
        }
        menu.addItem(submenu("复制记着的", items + [.separator(), item("全部忘掉", action: #selector(forgetKeepsakes))]))
        menu.addItem(.separator())
    }

    /// Sends files, or copies of them, to a folder. They are on their way at once; that they go through the
    /// slime is only for show.
    private func send(_ files: [URL], to folder: URL, copying: Bool = false, at point: CGPoint, _ slime: Slime,
                      refusals given: [Stomach.Refusal?]? = nil) -> Bool {
        let refusals = given ?? files.map { refusal(for: $0, slime) }
        let sent = zip(files, refusals).filter { $0.1 == nil }.map(\.0)
        guard !sent.isEmpty, let pet = slime.pet else { return false }
        // However many there are, a mouthful is enough to see.
        let shown = sent.prefix(Stomach.capacity).map { file in
            PetWindowController.Morsel(id: UUID(), picture: Belly.square(NSWorkspace.shared.icon(forFile: file.path)),
                                       eatenAt: Date(), duration: 3600)
        }
        pet.swallow(shown, at: point, chewing: false)
        habitEngine?.feed()
        let started = Date()
        Task {
            let places = await slime.stomach.send(sent, to: folder, copying: copying)
            // Should that be the downloads folder, they are no new downloads.
            downloads?.overlook(places.compactMap { $0 })
            let left = PetWindowController.swallowingTime(shown.count) - Date().timeIntervalSince(started)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            let arrived = zip(shown, places).filter { $0.1 != nil }.map(\.0.id)
            for (morsel, place) in zip(shown, places) where place == nil { slime.pet?.spitOut(morsel.id) }
            if !arrived.isEmpty { slime.pet?.sendOff(arrived) }
            let stayed = zip(sent, places).filter { $0.1 == nil }.map(\.0)
            let refused = refusals.compactMap { $0 }.first
            (slime.pet ?? petController)?.say(stayed.isEmpty ? refused.map(speech.refuses) ?? speech.sent(sent, to: folder, stayed: [], copying: copying)
                : speech.sent(sent, to: folder, stayed: stayed))
        }
        return true
    }

    /// Shows in its belly what is in its stomach and what it holds: from when the app last stopped, or
    /// from before it was put away.
    private func fillBelly(of slime: Slime) {
        guard let scene = slime.pet?.scene else { return }
        for meal in slime.stomach.meals {
            scene.hold(id: meal.id, picture: Belly.square(NSWorkspace.shared.icon(forFile: meal.current.path)),
                       eatenAt: meal.eatenAt, duration: meal.duration)
            loadThumbnail(for: meal, slime)
        }
        // The files it holds are not looked at before they are asked for: that could have the system
        // ask for permission, out of the blue.
        for bundle in pocket.bundles(of: slime.id) {
            guard let first = bundle.files.first else { continue }
            let kind = first.isFolder ? .folder : UTType(filenameExtension: (first.path as NSString).pathExtension) ?? .data
            let icon = Belly.square(NSWorkspace.shared.icon(for: kind))
            scene.hold(id: bundle.id, picture: Belly.numbered(icon, bundle.files.count), eatenAt: Belly.kept, duration: 1)
        }
    }

    // MARK: - The Mac

    private func feelTheMac() {
        // `--feel low|busy|full` makes that up, for this launch: to see what it looks like.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--feel") {
            var made = MacReading(battery: 1, processor: 0, diskFree: 300_000_000_000, diskSize: 500_000_000_000)
            switch arguments.dropFirst(index + 1).first {
            case "low": made = MacReading(battery: 0.18, isPluggedIn: false)
            case "full": made.diskFree = 12_000_000_000
            default:
                made.processor = 1
                felt(made, at: Date().addingTimeInterval(-MacFeelings.hardFor))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.felt(made) }
            return
        }
        guard preferences.sensesMac else {
            sense?.stop()
            sense = nil
            feelings = MacFeelings()
            return showFeelings()
        }
        guard sense == nil else { return }
        let sense = MacSense { [weak self] in self?.felt($0) }
        self.sense = sense
        sense.start()
    }

    func felt(_ reading: MacReading, at now: Date = Date()) {
        let events = feelings.take(reading, at: now)
        guard !events.isEmpty else { return }
        showFeelings()
        for event in events {
            guard let line = speech.feels(event, reading, at: now) else { continue }
            if event == .pluggedIn { petController?.playReaction(.happy, duration: 1.4, effect: ("bolt.fill", NSColor(hex: "#FFD84D")!)) }
            tell(line, still: { [weak self] in self?.holds(event) ?? false })
        }
    }

    /// Whether what was felt then is still so.
    private func holds(_ event: MacFeelings.Event) -> Bool {
        switch event {
        case .low, .veryLow: return feelings.isLow
        case .busy: return feelings.isBusy
        case .full: return feelings.isFull
        case .pluggedIn, .calm, .roomAgain: return true
        }
    }

    /// Has one of them say it as soon as one is standing still, if it is still so by then.
    private func tell(_ line: String, tries: Int = 20, still: @escaping () -> Bool) {
        guard still() else { return }
        if let pet = roster.slimes.compactMap(\.pet).first(where: { $0.isIdle && !$0.isSpeaking }) { return pet.say(line) }
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.tell(line, tries: tries - 1, still: still) }
    }

    private func showFeelings() {
        for slime in roster.slimes { showFeelings(on: slime) }
    }
    private func showFeelings(on slime: Slime) {
        slime.pet?.feel(weary: feelings.isLow, hot: feelings.isBusy, stuffed: feelings.isFull)
    }

    // MARK: - Downloads

    private func watchDownloads() {
        // `--downloads <folder>` watches another one, for this launch: to try it out.
        let arguments = ProcessInfo.processInfo.arguments
        let other = arguments.firstIndex(of: "--downloads").flatMap { arguments.dropFirst($0 + 1).first }.map { URL(fileURLWithPath: $0, isDirectory: true) }
        guard preferences.asksAboutDownloads || other != nil else {
            downloads?.stop()
            downloads = nil
            arrivals.forgetAll()
            settingsViewModel.seesDownloads = nil
            return
        }
        guard downloads == nil, let folder = other ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let watcher = DownloadWatcher(folder: folder, onArrival: { [weak self] in self?.arrived($0) },
                                      onAccess: { [weak self] in self?.lookedIntoDownloads($0) })
        downloads = watcher
        watcher.start()
    }

    private func lookedIntoDownloads(_ worked: Bool) {
        guard downloads != nil else { return }
        settingsViewModel.seesDownloads = worked
    }

    /// New files: one of them asks about them as soon as it has nothing else to do.
    func arrived(_ files: [URL]) {
        arrivals.add(files)
        askAboutArrivals()
    }

    private func askAboutArrivals() {
        askTimer?.invalidate()
        askTimer = nil
        guard !arrivals.isEmpty, !roster.slimes.contains(where: { $0.pet?.isAsking == true }) else { return }
        // Rather one with room in its stomach, in case it is to be deleted.
        let idle = roster.slimes.filter { $0.pet?.isIdle == true }
        guard let slime = idle.first(where: hasRoom) ?? idle.first, let pet = slime.pet else {
            return askLater()
        }
        let files = arrivals.next()
        guard !files.isEmpty else { return }
        let words = speech.asksAbout(files)
        pet.ask(words.title, detail: words.detail, holding: Self.icons(of: files).first ?? nil,
                answers: [("留着", false), ("归档", false), ("删除", true)]) { [weak self, weak slime] reply in
            guard let self, let slime else { return }
            if reply != .interrupted { self.arrivals.settle(files) }
            switch reply {
            case .answer(1): self.file(files, slime)
            case .answer(2): self.discard(files, slime)
            case .answer, .ignored, .interrupted: break
            }
            // There may be more by now.
            self.askLater()
        }
    }

    private func askLater() {
        guard !arrivals.isEmpty, askTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in Task { @MainActor in self?.askAboutArrivals() } }
        RunLoop.main.add(timer, forMode: .common)
        askTimer = timer
    }

    /// Puts downloads where they are to be filed. With no folder chosen yet, that is asked for; if
    /// none is given they stay where they are.
    private func file(_ files: [URL], _ slime: Slime) {
        if settingsViewModel.downloadsFolder == nil {
            NSApp.activate(ignoringOtherApps: true)
            guard settingsViewModel.chooseDownloadsFolder() else { return }
        }
        guard let folder = settingsViewModel.downloadsFolder, let pet = slime.pet else { return }
        slime.stomach.destination = .folder(folder)
        _ = send(files, to: folder, at: pet.scene.mouthInWindow, slime, refusals: files.map { slime.stomach.refusal(for: $0) })
    }

    /// Has downloads digested, whatever it does with files otherwise: until then they can be had back.
    private func discard(_ files: [URL], _ slime: Slime) {
        guard let pet = slime.pet else { return }
        readStomachSettings(of: slime)
        slime.stomach.destination = .trash
        if !digest(files, at: pet.scene.mouthInWindow, slime) { pet.say(speech.refuses(slime.stomach.refusal(for: files[0]) ?? .full)) }
    }

    private func readStomachSettings(of slime: Slime) {
        let preferences = slime.preferences
        slime.stomach.digestionTime = digestionOverride ?? preferences.digestionTime
        // Without a folder there is still somewhere meant for it: it then refuses, and says why.
        slime.stomach.destination = preferences.job == .folder
            ? .folder(URL(fileURLWithPath: preferences.digestedFolderPath ?? "/dev/null"), copying: preferences.sendsCopies) : .trash
    }

    /// Shows what is in the file rather than its plain icon, where the system can.
    private func loadThumbnail(for meal: Stomach.Meal, _ slime: Slime) { loadThumbnail(of: meal.current, for: meal.id, slime) }

    private func loadThumbnail(of file: URL, for id: UUID, count: Int = 1, _ slime: Slime) {
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 96, height: 96), scale: 2,
                                                   representationTypes: .thumbnail)
        request.iconMode = true
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak slime] thumbnail, _ in
            guard let image = thumbnail?.nsImage else { return }
            Task { @MainActor in
                if let picture = Belly.numbered(Belly.square(image), count) { slime?.pet?.scene.belly.setPicture(picture, for: id) }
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
        for slime in roster.slimes {
            for outcome in await slime.stomach.digest() {
                if case .digested(let meal) = outcome {
                    slime.pet?.finishDigesting(meal.id)
                } else {
                    slime.pet?.spitOut(outcome.meal.id)
                }
                // Let go or put away in the meantime, it leaves the telling to another.
                (slime.pet ?? petController)?.say(speech.digested(outcome))
            }
            slime.refreshMeals()
        }
        endDigestionIfEmpty()
    }

    private func endDigestionIfEmpty() {
        guard roster.slimes.allSatisfy(\.stomach.isEmpty) else { return }
        digestionTimer?.invalidate()
        digestionTimer = nil
    }

    /// Spits out the files the menu item stands for.
    @objc private func spitOut(_ sender: NSMenuItem) {
        letOut(sender.representedObject as? [UUID] ?? [])
    }

    private func letOut(_ wanted: [UUID]) {
        for slime in roster.slimes {
            let own = slime.stomach.meals.map(\.id).filter(wanted.contains)
            guard !own.isEmpty else { continue }
            let files = own.compactMap { slime.stomach.spitOut($0) }
            for file in files { slime.pet?.spitOut(file.meal.id) }
            (slime.pet ?? petController)?.say(speech.spatOut(files))
            slime.refreshMeals()
        }
        endDigestionIfEmpty()
    }

    /// What is in the stomach, to be had back.
    private func addStomach(to menu: NSMenu, _ meals: [Stomach.Meal]) {
        func spitOutItem(_ title: String, _ meals: [Stomach.Meal]) -> NSMenuItem {
            let option = item(title, action: #selector(spitOut(_:)))
            option.representedObject = meals.map(\.id)
            return option
        }
        guard let first = meals.first else { return }
        if meals.count == 1 {
            menu.addItem(spitOutItem("吐出「\(PetSpeech.short(first.name))」", [first]))
        } else {
            let names = meals.map { spitOutItem(PetSpeech.short($0.name, to: 24), [$0]) }
            menu.addItem(submenu("吐出来", [spitOutItem("全部", meals), .separator()] + names))
        }
        menu.addItem(.separator())
    }

    private func play(_ sound: PetSound) {
        guard preferences.soundEnabled else { return }
        PetSoundPlayer.play(sound, volume: preferences.soundVolume)
    }

    /// The slime whose menu the item is in, or `nil` in the status menu.
    private func slime(of item: NSMenuItem) -> Slime? { roster[item.representedObject as? String] }
    @objc private func feedPet(_ sender: NSMenuItem) { care(.feed, for: slime(of: sender)) }
    @objc private func playWithPet(_ sender: NSMenuItem) { care(.play, for: slime(of: sender)) }
    @objc private func putPetToSleep(_ sender: NSMenuItem) { care(.sleep, for: slime(of: sender)) }
    @objc private func groomPet(_ sender: NSMenuItem) { care(.groom, for: slime(of: sender)) }

    /// Switches the pets on screen to another character.
    private func activate(_ id: String) {
        guard let character = characterStore.characters.first(where: { $0.id == id }) else { return }
        do {
            characterStore.select(character)
            for slime in roster.slimes { try slime.pet?.apply(character: character) }
            settingsViewModel.reloadCharacters()
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc private func screenParametersChanged() {
        for slime in roster.slimes { slime.pet?.reconcileAfterScreenChange() }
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
        for slime in roster.slimes { slime.pet?.setRestingState(PetVisualState.resting(for: state.mood)) }
        settingsViewModel.update(with: state)
        // It says so when it turns hungry, sleepy or low, and again when it is alright once more; not
        // when it is only so because it was relieved of having needs.
        if let remark = speech.remark(on: state), preferences.careEnabled { petController?.say(remark) }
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
    /// It is the menu of one slime, or of all of them.
    func populate(_ menu: NSMenu, for slime: Slime? = nil) {
        menu.autoenablesItems = false
        addStomach(to: menu, (slime.map { [$0] } ?? roster.slimes).flatMap(\.stomach.meals))
        addPocket(to: menu, slime.map { pocket.bundles(of: $0.id) } ?? pocket.bundles)
        addKeepsakes(to: menu)
        let care = submenu("照顾", [
            item("喂食", action: #selector(feedPet)), item("玩耍", action: #selector(playWithPet)),
            item("哄睡", action: #selector(putPetToSleep)), item("护理", action: #selector(groomPet)),
        ])
        care.submenu?.items.forEach { $0.representedObject = slime?.id }
        if preferences.careEnabled { menu.addItem(care) }
        let settings = item("设置…", action: #selector(openSettingsFromMenu), key: ",")
        settings.representedObject = slime?.id
        menu.addItem(settings)
        menu.addItem(.separator())
        addWhoIsOut(to: menu, slime)
        menu.addItem(item("退出", action: #selector(terminate), key: "q"))
    }

    @objc private func openSettingsFromMenu(_ sender: NSMenuItem) {
        // Opened from a slime, they are about that slime.
        if let slime = slime(of: sender) { settingsViewModel.chosenID = slime.id }
        openSettings()
    }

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
        if key == .careEnabled { habitEngine?.evaluate() }
        if key == .asksAboutDownloads { watchDownloads() }
        if key == .sensesMac { feelTheMac() }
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
        settingsViewModel.onSelectCharacter = { [weak self] character in
            self?.activate(character.id)
        }
        settingsViewModel.onLetGo = { [weak self] id in self?.letGo([id]) }
        settingsViewModel.onSpitOut = { [weak self] id in self?.letOut([id]) }
        settingsViewModel.onCare = { [weak self] action in
            self?.care(action)
        }
        settingsViewModel.onAddSlime = { [weak self] in self?.addSlime() }
        settingsViewModel.onSetOut = { [weak self] slime, isOut in self?.setOut(isOut, slime) }
        settingsViewModel.onRemoveSlime = { [weak self] slime in self?.removeSlime(slime) }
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
            window.contentMinSize = NSSize(width: 660, height: 510)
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

    @objc func hidePet() {
        roster.hideAll()
        arrange()
    }

    @objc func showPet() {
        roster.showAgain()
        arrange()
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
