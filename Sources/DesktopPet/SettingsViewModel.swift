import Foundation
import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class SettingsViewModel {
    // MARK: Generating a pet from photos

    var petName: String = "咪咪"
    var cartoonizerMode: CartoonizerMode = .local
    var cloudEndpointURL: String = ""
    var selectedSpecies: Species = .cat
    var statusMessage: String = ""
    var isProcessing: Bool = false
    var hasCustomPet: Bool = false
    var previewImage: NSImage?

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
    var askForFolder: (URL?) -> URL? = { current in
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = current
        panel.prompt = "选这个文件夹"
        panel.message = "消化完的文件会送到这里"
        return panel.runModal() == .OK ? panel.url : nil
    }
    /// Whether digested files go to a folder. Switched on with none chosen yet, it asks for one, and
    /// stays as it was if none is given.
    var digestedToFolder: Bool {
        get { preferences.digestedToFolder }
        set {
            if newValue, digestedFolder == nil, !chooseFolder() { return }
            preferences.digestedToFolder = newValue
        }
    }
    /// The chosen folder, if it is (still) there.
    var digestedFolder: URL? {
        preferences.digestedFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) }.flatMap { Stomach.isFolder($0) ? $0 : nil }
    }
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
    /// Whether the pet on screen can have its body recoloured (packs made from photos cannot, yet).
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
    var onPetGenerated: ((PetCharacter) -> Void)?
    var onSelectCharacter: ((PetCharacter) -> Void)?
    var onCare: ((CareAction) -> Void)?
    var onSpitOut: ((UUID) -> Void)?
    /// Has another slime come along, and returns it.
    var onAddSlime: (() -> Slime?)?
    var onRemoveSlime: ((Slime) -> Void)?

    func addSlime() {
        if let slime = onAddSlime?() { chosenID = slime.id }
    }
    /// What a slime is called: by the name of its looks until it is given one.
    func name(of preferences: PetPreferences) -> String { preferences.name ?? activeCharacter?.manifest.displayName ?? "" }

    private let segmenter: LocalSegmenting
    private let cartoonizer: Cartoonizing
    private let assetBuilder: AssetBuilder
    private let profileStore: ProfileStore
    private let characterStore: CharacterStore

    init(
        segmenter: LocalSegmenting = LocalSegmenter(),
        cartoonizer: Cartoonizing = Cartoonizer(),
        assetBuilder: AssetBuilder = AssetBuilder(),
        profileStore: ProfileStore? = nil,
        characterStore: CharacterStore? = nil,
        preferences: PetPreferences? = nil
    ) {
        self.segmenter = segmenter
        self.cartoonizer = cartoonizer
        self.assetBuilder = assetBuilder
        self.profileStore = profileStore ?? .shared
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

    func resetState() {
        petName = "咪咪"
        selectedMood = .happy
        cartoonizerMode = .local
        cloudEndpointURL = ""
        selectedSpecies = .cat
        statusMessage = ""
        isProcessing = false
    }

    // MARK: Generating a pet from photos

    func generatePet(from sourceURL: URL) async {
        isProcessing = true
        statusMessage = "正在处理…"
        previewImage = NSImage(contentsOf: sourceURL)
        defer { isProcessing = false }

        do {
            let profile = PetProfile(
                name: petName.isEmpty ? "咪咪" : petName,
                species: selectedSpecies,
                sourceImagePath: sourceURL.path,
                isCustom: true,
                cartoonizerMode: cartoonizerMode
            )

            let workDir = profileStore.atlasDirectory(for: profile.id)
            let segmented = try await segmenter.segmentPet(from: sourceURL, outputDirectory: workDir)
            cartoonizer.setCloudEndpoint(URL(string: cloudEndpointURL))
            let cartoonURL = try await cartoonizer.cartoonize(segmented.cutoutURL, mode: cartoonizerMode)
            _ = try assetBuilder.buildAtlas(from: cartoonURL, outputDirectory: workDir)

            // The pet engine only understands character packs, so the generated frames become one.
            let packDirectory = workDir.appendingPathComponent("Character", isDirectory: true)
            try CharacterPackComposer.writePack(
                id: "custom-" + profile.id.uuidString,
                name: profile.name,
                framesIn: workDir,
                to: packDirectory
            )

            profile.spriteAtlasDirectory = workDir.path
            profile.avatarAssetPath = cartoonURL.path
            try profileStore.save(profile)
            let character = try characterStore.importPackage(from: packDirectory)

            reloadCharacters()
            hasCustomPet = true
            statusMessage = "生成成功！"
            onPetGenerated?(character)
        } catch {
            statusMessage = "生成失败：\(error.localizedDescription)"
        }
    }
}
