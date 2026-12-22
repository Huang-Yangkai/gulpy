import AppKit
import Foundation

// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
// Local changes: chat-only fields (persona, spoken name, wake words) were removed; the visual
// states `hungry` and `bored` were added for the habit system, and `carried`, `dizzy`, `petted`,
// `annoyed` and `yawning` for being handled and for the time of day, `eating` and `chewing` for files; so were `blinkFrame` and the
// sheets for drawing the body as real glass (`glassSheet`, `lensSheet`).

public struct PetGrid: Codable, Equatable {
    public let columns: Int
    public let rows: Int
}

public struct PetPoint: Codable, Equatable {
    public let x: Double
    public let y: Double
}

public struct PetRect: Codable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
}

public struct EyeTrackingConfig: Codable, Equatable {
    public let leftEye: PetPoint
    public let rightEye: PetPoint
    public let maskSize: PetPoint
    public let pupilSize: PetPoint
    public let maxOffset: PetPoint
    public let visibleStates: [String]
}

/// Describes one character pack: a grid sprite sheet plus, for each visual state, the grid cells to play.
public struct PetManifest: Codable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let pixelArt: Bool?
    public let spriteSheet: String
    public let grid: PetGrid
    public let stateFrames: [String: [Int]]
    public let frameDuration: Double
    public let walkFrameDuration: Double?
    public let hitPadding: Double?
    public let hitArea: PetRect?
    public let eyeTracking: EyeTrackingConfig?
    /// A second sheet on the same grid, drawn on top of the first: the face, highlights and the like.
    /// It is left alone when the body is recoloured.
    public let detailsSheet: String?
    /// The body's typical colour, as #RRGGBB. Packs that state it can be recoloured at runtime.
    public let tintBaseColor: String?
    /// Two more sheets on the same grid, for pets drawn as real glass (see `GlassRenderer`).
    /// `glassSheet` is the body without its material, only what is mirrored on its surface, and
    /// `lensSheet` says how each frame bends light. A pack that has both can refract the desktop
    /// behind it. Optional.
    public let glassSheet: String?
    public let lensSheet: String?
    /// Where the pet's body is inside one frame, as fractions of the frame counted from its
    /// bottom-left corner. The app fits this box, not the whole frame, into the window, so that
    /// artwork may leave empty space around the pet for it to move in. Optional.
    public let body: PetRect?
    /// A cell with the eyes shut, shown for a moment now and then while the pet is idle, at
    /// moments of the app's choosing rather than on a fixed beat. Optional.
    public var blinkFrame: Int? = nil

    /// Cells to play for a state. A pack without art for a state falls back to its idle cells.
    public func frames(for state: PetVisualState) -> [Int] {
        stateFrames[state.rawValue] ?? stateFrames[PetVisualState.idle.rawValue] ?? [0]
    }

    public var usesPixelArtFiltering: Bool { pixelArt ?? true }
    public var effectiveHitPadding: CGFloat { CGFloat(max(hitPadding ?? 4, 0)) }
}

/// The looks the pet can take on. `idle` through `sleepy` come from OceanPet;
/// `hungry` and `bored` were added here for the habit system.
public enum PetVisualState: String, Codable, CaseIterable {
    case idle
    case talking
    case happy
    case walkLeft
    case walkRight
    case confused
    case sleepy
    case hungry
    case bored
    // Added here for being handled: held up in the air, spun round until dizzy, and stroked.
    case carried
    case dizzy
    case petted
    // Poked once too often, and a yawn.
    case annoyed
    case yawning
    // Mouth wide open for a file, and munching on it.
    case eating
    case chewing
}

public struct PetCharacter: Identifiable, Equatable {
    public let manifest: PetManifest
    public let directoryURL: URL
    public let isBundled: Bool

    public var id: String { manifest.id }
    public var spriteSheetURL: URL { directoryURL.appendingPathComponent(manifest.spriteSheet) }
    public var detailsSheetURL: URL? {
        manifest.detailsSheet.map { directoryURL.appendingPathComponent($0) }
    }
    public var glassSheetURL: URL? {
        manifest.glassSheet.map { directoryURL.appendingPathComponent($0) }
    }
    public var lensSheetURL: URL? {
        manifest.lensSheet.map { directoryURL.appendingPathComponent($0) }
    }
    /// Whether the body can be drawn as real glass: it takes both of the extra sheets.
    public var canRefract: Bool { glassSheetURL != nil && lensSheetURL != nil }

    public static func == (lhs: PetCharacter, rhs: PetCharacter) -> Bool {
        lhs.manifest == rhs.manifest && lhs.directoryURL == rhs.directoryURL
    }
}

public enum PetPackageError: LocalizedError {
    case missingManifest
    case invalidManifest
    case unsafeIdentifier
    case unsafeSpritePath
    case missingSprite
    case duplicateIdentifier

    public var errorDescription: String? {
        switch self {
        case .missingManifest: return "角色包中缺少 pet.json。"
        case .invalidManifest: return "pet.json 格式不正确，或网格尺寸无效。"
        case .unsafeIdentifier: return "角色 id 只能包含字母、数字、短横线和下划线。"
        case .unsafeSpritePath: return "精灵图必须直接放在角色包目录中。"
        case .missingSprite: return "找不到 pet.json 指定的精灵图。"
        case .duplicateIdentifier: return "已经存在相同 id 的角色，请先修改 pet.json 中的 id。"
        }
    }
}
