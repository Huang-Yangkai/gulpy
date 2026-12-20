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
    var onPetGenerated: ((PetProfile) -> Void)?

    private let segmenter: LocalSegmenting
    private let cartoonizer: Cartoonizing
    private let assetBuilder: AssetBuilder
    private let profileStore: ProfileStore

    init(
        segmenter: LocalSegmenting = LocalSegmenter(),
        cartoonizer: Cartoonizing = Cartoonizer(),
        assetBuilder: AssetBuilder = AssetBuilder(),
        profileStore: ProfileStore? = nil
    ) {
        self.segmenter = segmenter
        self.cartoonizer = cartoonizer
        self.assetBuilder = assetBuilder
        self.profileStore = profileStore ?? .shared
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

            profile.spriteAtlasDirectory = workDir.path
            profile.avatarAssetPath = cartoonURL.path
            try profileStore.save(profile)

            hasCustomPet = true
            statusMessage = "生成成功！"
            onPetGenerated?(profile)
        } catch {
            statusMessage = "生成失败：\(error.localizedDescription)"
        }
    }
}
