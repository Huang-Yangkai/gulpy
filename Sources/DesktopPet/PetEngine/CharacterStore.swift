import AppKit
import Foundation

/// Loads character packs (the bundled ones plus anything the user imported) and remembers which is active.
/// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
@MainActor
public final class CharacterStore: ObservableObject {
    /// The pack shown when nothing has been selected yet.
    public static let defaultCharacterID = "jelly"

    @Published public private(set) var characters: [PetCharacter] = []
    @Published public private(set) var active: PetCharacter?

    private let selectedKey = "desktoppet.selected-character"

    public init() {
        reload()
    }

    public func reload() {
        var loaded: [PetCharacter] = []
        if let bundledRoot = bundledCharactersRoot(),
           let urls = try? FileManager.default.contentsOfDirectory(at: bundledRoot, includingPropertiesForKeys: nil) {
            loaded.append(contentsOf: urls.compactMap { try? Self.loadCharacter(at: $0, bundled: true) })
        }
        if let urls = try? FileManager.default.contentsOfDirectory(at: AppPaths.characters, includingPropertiesForKeys: nil) {
            loaded.append(contentsOf: urls.compactMap { try? Self.loadCharacter(at: $0, bundled: false) })
        }
        characters = loaded.sorted { $0.manifest.displayName.localizedCompare($1.manifest.displayName) == .orderedAscending }
        let preferred = UserDefaults.standard.string(forKey: selectedKey)
        active = characters.first { $0.id == preferred }
            ?? characters.first { $0.id == Self.defaultCharacterID }
            ?? characters.first
    }

    private func bundledCharactersRoot() -> URL? {
        // `Bundle.module` finds the SwiftPM resource bundle both under `swift run` and inside a
        // packaged .app, where scripts/build-app.sh puts it in Contents/Resources.
        return Bundle.module.url(forResource: "Characters", withExtension: nil, subdirectory: "Resources")
    }

    public func select(_ character: PetCharacter) {
        active = character
        UserDefaults.standard.set(character.id, forKey: selectedKey)
    }

    /// Validates a pack, copies it next to the other imported characters and makes it the active one.
    @discardableResult
    public func importPackage(from source: URL) throws -> PetCharacter {
        let candidate = try Self.loadCharacter(at: source, bundled: false)
        guard !characters.contains(where: { $0.id == candidate.id }) else { throw PetPackageError.duplicateIdentifier }
        let target = AppPaths.characters.appendingPathComponent(candidate.id, isDirectory: true)
        try FileManager.default.copyItem(at: source, to: target)
        reload()
        guard let imported = characters.first(where: { $0.id == candidate.id }) else { throw PetPackageError.invalidManifest }
        select(imported)
        return imported
    }

    /// Reads and validates one pack folder without copying or selecting it.
    nonisolated static func loadCharacter(at directory: URL, bundled: Bool) throws -> PetCharacter {
        let manifestURL = directory.appendingPathComponent("pet.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { throw PetPackageError.missingManifest }
        let manifest: PetManifest
        do {
            manifest = try JSONDecoder().decode(PetManifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            throw PetPackageError.invalidManifest
        }
        guard manifest.grid.columns > 0, manifest.grid.rows > 0,
              manifest.grid.columns * manifest.grid.rows <= 256 else { throw PetPackageError.invalidManifest }
        let validID = manifest.id.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
        guard validID else { throw PetPackageError.unsafeIdentifier }
        guard URL(fileURLWithPath: manifest.spriteSheet).lastPathComponent == manifest.spriteSheet else {
            throw PetPackageError.unsafeSpritePath
        }
        let spriteURL = directory.appendingPathComponent(manifest.spriteSheet)
        guard FileManager.default.fileExists(atPath: spriteURL.path), NSImage(contentsOf: spriteURL) != nil else {
            throw PetPackageError.missingSprite
        }
        if let details = manifest.detailsSheet {
            // The details sheet sits next to the sprite sheet, so it has to be a plain file name too.
            guard URL(fileURLWithPath: details).lastPathComponent == details,
                  FileManager.default.fileExists(atPath: directory.appendingPathComponent(details).path) else {
                throw PetPackageError.missingSprite
            }
        }
        return PetCharacter(manifest: manifest, directoryURL: directory, isBundled: bundled)
    }
}
