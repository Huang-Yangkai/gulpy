import Foundation
import SwiftData

@Model
final class PetProfile {
    @Attribute(.unique) var id: UUID
    var name: String
    var species: Species
    var createdAt: Date
    var avatarAssetPath: String?
    var spriteAtlasDirectory: String?
    var sourceImagePath: String?
    var isCustom: Bool
    var cartoonizerMode: CartoonizerMode
    var personality: Personality = Personality.playful

    init(
        id: UUID = UUID(),
        name: String,
        species: Species = .cat,
        createdAt: Date = Date(),
        avatarAssetPath: String? = nil,
        spriteAtlasDirectory: String? = nil,
        sourceImagePath: String? = nil,
        isCustom: Bool = false,
        cartoonizerMode: CartoonizerMode = .local,
        personality: Personality = .playful
    ) {
        self.id = id
        self.name = name
        self.species = species
        self.createdAt = createdAt
        self.avatarAssetPath = avatarAssetPath
        self.spriteAtlasDirectory = spriteAtlasDirectory
        self.sourceImagePath = sourceImagePath
        self.isCustom = isCustom
        self.cartoonizerMode = cartoonizerMode
        self.personality = personality
    }
}

enum Species: String, Codable, CaseIterable, Identifiable {
    case cat
    case dog
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cat: return "猫"
        case .dog: return "狗"
        case .other: return "其他"
        }
    }
}

enum CartoonizerMode: String, Codable, CaseIterable, Identifiable {
    case local
    case cloud
    case hybrid

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .local: return "本地基础"
        case .cloud: return "云端卡通化"
        case .hybrid: return "本地+云端"
        }
    }
}
