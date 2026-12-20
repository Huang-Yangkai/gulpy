import Foundation
import AppKit
import Observation

@MainActor
@Observable
final class SettingsViewModel {
    var petName: String = "咪咪"
    var selectedMood: PetState.Mood = .happy {
        didSet {
            onMoodChanged?(selectedMood)
        }
    }
    var isAlwaysOnTop: Bool = true
    var cartoonizerMode: CartoonizerMode = .local
    var cloudEndpointURL: String = ""
    var selectedSpecies: Species = .cat
    var statusMessage: String = ""
    var isProcessing: Bool = false
    var hasCustomPet: Bool = false
    var previewImage: NSImage?

    var onMoodChanged: ((PetState.Mood) -> Void)?
    var onPetGenerated: ((PetCharacter) -> Void)?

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
        characterStore: CharacterStore? = nil
    ) {
        self.segmenter = segmenter
        self.cartoonizer = cartoonizer
        self.assetBuilder = assetBuilder
        self.profileStore = profileStore ?? .shared
        self.characterStore = characterStore ?? CharacterStore()
    }

    /// Mirrors the habit engine so the mood picker shows the pet's real mood.
    func update(with state: PetState) {
        if selectedMood != state.mood {
            selectedMood = state.mood
        }
    }

    func resetState() {
        petName = "咪咪"
        selectedMood = .happy
        isAlwaysOnTop = true
        cartoonizerMode = .local
        cloudEndpointURL = ""
        selectedSpecies = .cat
        statusMessage = ""
        isProcessing = false
    }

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

            hasCustomPet = true
            statusMessage = "生成成功！"
            onPetGenerated?(character)
        } catch {
            statusMessage = "生成失败：\(error.localizedDescription)"
        }
    }
}
