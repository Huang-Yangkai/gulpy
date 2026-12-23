import Foundation
import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class SettingsViewModel {
    // MARK: Settings

    /// The slimes there are, once the app has them. Without, there are only the settings.
    var roster: SlimeRoster?
    var slimes: [Slime] { roster?.slimes ?? [] }
    /// The one the panel is about: what is its own is set for it alone.
    var chosenID = Slime.firstID
    var chosen: Slime? { roster?[chosenID] ?? roster?.first }
    /// Everything the user can configure about it. The panel binds straight to it.
    var preferences: PetPreferences { chosen?.preferences ?? givenPreferences }
    private let givenPreferences: PetPreferences
    /// The pets that can be shown right now.
    private(set) var characters: [PetCharacter] = []
    var selectedCharacterID: String = ""
    /// The pet's needs, forwarded from the habit engine.
    private(set) var needs = PetState()
    /// What is in its stomach.
    var meals: [Stomach.Meal] { chosen?.meals ?? [] }
    /// Asks the user for a folder. Tests bring their own.
    var askForFolder: (URL?) -> URL? = { current in pickFolder(current, for: "喂它的文件会马上送到这里") }
    var askForDownloadsFolder: (URL?) -> URL? = { current in pickFolder(current, for: "点“归档”的下载会送到这里") }
    private static func pickFolder(_ current: URL?, for purpose: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = current
        panel.prompt = "选这个文件夹"
        panel.message = purpose
        return panel.runModal() == .OK ? panel.url : nil
    }
    /// What it does with files. Told to send them with no folder chosen yet, it asks for one, and
    /// goes on as it was if none is given.
    var job: Job {
        get { preferences.job }
        set {
            if newValue == .folder, digestedFolder == nil, !chooseFolder() { return }
            preferences.job = newValue
            if newValue == .read { TextReader.prepare() }
        }
    }
    /// What the slimes remember, once the app has them.
    var keepsakes: Keepsakes?
    /// What they hold.
    var pocket: Pocket?
    var held: [Pocket.Bundle] { chosen.flatMap { pocket?.bundles(of: $0.id) } ?? [] }
    var onLetGo: ((UUID) -> Void)?
    /// The chosen folder, if it is (still) there.
    var digestedFolder: URL? {
        preferences.digestedFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) }.flatMap { Stomach.isFolder($0) ? $0 : nil }
    }
    /// Where downloads are filed, if it is (still) there.
    var downloadsFolder: URL? {
        shared.downloadsFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) }.flatMap { Stomach.isFolder($0) ? $0 : nil }
    }
    private var shared: PetPreferences { roster?.first.preferences ?? givenPreferences }
    @discardableResult
    func chooseDownloadsFolder() -> Bool {
        guard let folder = askForDownloadsFolder(downloadsFolder) else { return false }
        shared.downloadsFolderPath = folder.path
        return true
    }
    /// Whether the downloads folder could be looked into; `nil` until that has been tried.
    var seesDownloads: Bool?

    @discardableResult
    func chooseFolder() -> Bool {
        guard let folder = askForFolder(digestedFolder) else { return false }
        preferences.digestedFolderPath = folder.path
        return true
    }
    /// The pet's current mood. Setting it by hand only previews a look until the next update.
    var selectedMood: PetState.Mood = .happy {
        didSet {
            onMoodChanged?(selectedMood)
        }
    }
    /// The body colour shown in the panel: the chosen one, or the pet's own until the user picks one.
    var bodyColor: Color {
        get { Color(preferences.bodyColor ?? activeCharacter?.manifest.tintBaseColor.flatMap(NSColor.init(hex:)) ?? .white) }
        set { preferences.bodyColorHex = NSColor(newValue).hexString }
    }
    /// Whether the pet on screen can have its body recoloured.
    var canRecolorBody: Bool { activeCharacter?.manifest.tintBaseColor != nil }
    /// Whether the pet is drawn as glass that refracts the desktop behind it.
    var refraction: Bool {
        get { preferences.refractionEnabled }
        set { preferences.refractionEnabled = newValue }
    }
    /// Whether the pet on screen can be drawn as glass at all: its artwork has to say how it bends
    /// light, and the Mac has to have a GPU the glass can be drawn with.
    var canRefract: Bool { GlassRenderer.isSupported && activeCharacter?.canRefract == true }
    /// Whether the screen may be recorded, which glass that shows the desktop takes.
    var screenCaptureAllowed: Bool { ScreenCaptureAccess.isAllowed }
    /// Whether the glass is drawn from a picture of the screen, and so needs that permission: when
    /// the user asks for it, or where the window server cannot bend the picture itself.
    var glassReadsTheScreen: Bool { preferences.glassUsesScreenCapture || !WindowServerGlass.isSupported }
    /// The pet on screen.
    var activeCharacter: PetCharacter? { characters.first { $0.id == selectedCharacterID } }

    /// The personality shown in the panel. Until the user picks one it is the pet's default,
    /// because `nil` in the preferences means "keep the pet's own nature".
    var personality: Personality {
        get { preferences.personality ?? .playful }
        set { preferences.personality = newValue }
    }

    var onMoodChanged: ((PetState.Mood) -> Void)?
    var onSelectCharacter: ((PetCharacter) -> Void)?
    var onCare: ((CareAction) -> Void)?
    var onSpitOut: ((UUID) -> Void)?
    /// Has another slime come along, and returns it.
    var onAddSlime: (() -> Slime?)?
    var onRemoveSlime: ((Slime) -> Void)?
    /// Has a slime come out onto the desktop, or puts it away.
    var onSetOut: ((Slime, Bool) -> Void)?
    /// Whether the chosen one is on the desktop.
    var isOut: Bool {
        get { chosen.map(isOut) ?? true }
        set { if let chosen { onSetOut?(chosen, newValue) } }
    }
    func isOut(_ slime: Slime) -> Bool { roster?.isOut(slime) ?? true }

    func addSlime() {
        if let slime = onAddSlime?() { chosenID = slime.id }
    }
    /// What a slime is called: by the name of its looks until it is given one.
    func name(of preferences: PetPreferences) -> String { preferences.name ?? activeCharacter?.manifest.displayName ?? "" }

    private let characterStore: CharacterStore

    init(
        characterStore: CharacterStore? = nil,
        preferences: PetPreferences? = nil
    ) {
        self.characterStore = characterStore ?? CharacterStore()
        givenPreferences = preferences ?? .shared
    }

    // MARK: Settings

    /// Reads the available pets again, e.g. after one was generated or imported.
    func reloadCharacters() {
        characters = characterStore.characters
        selectedCharacterID = characterStore.active?.id ?? ""
    }

    func selectCharacter(_ id: String) {
        guard let character = characters.first(where: { $0.id == id }) else { return }
        onSelectCharacter?(character)
    }

    func care(_ action: CareAction) {
        onCare?(action)
    }

    /// Mirrors the habit engine, so the panel shows the pet's real mood and needs.
    func update(with state: PetState) {
        needs = state
        if selectedMood != state.mood {
            selectedMood = state.mood
        }
    }
}
