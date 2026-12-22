import AppKit
import XCTest
@testable import DesktopPet

// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
final class ManifestTests: XCTestCase {
    @MainActor
    func testBundledCharacterLoads() throws {
        let store = CharacterStore()
        let jelly = try XCTUnwrap(store.characters.first { $0.id == "jelly" })

        XCTAssertEqual(store.active?.id, "jelly")
        XCTAssertTrue(store.characters.contains { $0.isBundled })
        XCTAssertNotNil(NSImage(contentsOf: jelly.spriteSheetURL))
        XCTAssertEqual(jelly.manifest.displayName, "果冻")
        XCTAssertEqual(jelly.manifest.grid, PetGrid(columns: 6, rows: 3))
        XCTAssertEqual(jelly.manifest.frames(for: .idle), [0], "blinking is left to the app")
        XCTAssertEqual(jelly.manifest.blinkFrame, 1)
        for state in [PetVisualState.carried, .dizzy, .petted] {
            XCTAssertNotEqual(jelly.manifest.frames(for: state), [0], "\(state) has a face of its own")
        }
        XCTAssertEqual(jelly.manifest.usesPixelArtFiltering, false)
        XCTAssertEqual(jelly.manifest.frames(for: .walkLeft), [4, 5])
        XCTAssertEqual(jelly.manifest.frames(for: .walkRight), [6, 7])
        XCTAssertEqual(jelly.manifest.walkFrameDuration, 0.30)
        // The body and the details are two sheets on the same grid, and the body can be recoloured.
        XCTAssertNotNil(NSImage(contentsOf: try XCTUnwrap(jelly.detailsSheetURL)))
        XCTAssertEqual(jelly.manifest.tintBaseColor, "#7CE6BB")
    }

    @MainActor
    func testEveryStateHasCellsInsideTheSheet() throws {
        let store = CharacterStore()
        let jelly = try XCTUnwrap(store.characters.first { $0.id == "jelly" })
        let cellCount = jelly.manifest.grid.columns * jelly.manifest.grid.rows

        for state in PetVisualState.allCases {
            let cells = jelly.manifest.frames(for: state)
            XCTAssertFalse(cells.isEmpty, "no cells for \(state)")
            XCTAssertTrue(cells.allSatisfy { (0..<cellCount).contains($0) }, "\(state) points outside the sheet: \(cells)")
        }
        // The habit states have art of their own rather than borrowing the idle cells.
        XCTAssertEqual(jelly.manifest.frames(for: .hungry), [10])
        XCTAssertEqual(jelly.manifest.frames(for: .bored), [11])
    }

    func testStatesWithoutArtFallBackToIdleCells() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DesktopPetPack-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sheet = try TestImageFactory.makePNG(filename: "pack-\(UUID().uuidString).png")
        try FileManager.default.moveItem(at: sheet, to: directory.appendingPathComponent("spritesheet.png"))
        let manifest: [String: Any] = [
            "id": "pack-test", "displayName": "测试", "spriteSheet": "spritesheet.png",
            "grid": ["columns": 1, "rows": 1], "stateFrames": ["idle": [0]], "frameDuration": 0.24,
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("pet.json"))

        let character = try CharacterStore.loadCharacter(at: directory, bundled: false)

        XCTAssertEqual(character.id, "pack-test")
        XCTAssertNil(character.manifest.detailsSheet)
        XCTAssertNil(character.manifest.tintBaseColor, "a pack without a base colour cannot be recoloured")
        XCTAssertEqual(character.manifest.frames(for: .hungry), [0])
        XCTAssertEqual(character.manifest.frames(for: .bored), [0])
        XCTAssertEqual(character.manifest.frames(for: .walkLeft), [0])
    }
}
