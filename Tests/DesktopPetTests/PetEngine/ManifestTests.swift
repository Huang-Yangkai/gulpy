import AppKit
import XCTest
@testable import DesktopPet

// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
final class ManifestTests: XCTestCase {
    @MainActor
    func testBundledCharacterLoads() throws {
        let store = CharacterStore()
        let spongeBob = try XCTUnwrap(store.characters.first { $0.id == "spongebob-pixel" })

        XCTAssertEqual(store.active?.id, "spongebob-pixel")
        XCTAssertTrue(store.characters.contains { $0.isBundled })
        XCTAssertNotNil(NSImage(contentsOf: spongeBob.spriteSheetURL))
        XCTAssertEqual(spongeBob.manifest.displayName, "卡通海绵宝宝")
        XCTAssertEqual(spongeBob.manifest.grid, PetGrid(columns: 6, rows: 2))
        XCTAssertEqual(spongeBob.manifest.frames(for: .idle), [0])
        XCTAssertEqual(spongeBob.manifest.frames(for: .walkLeft), [4, 5])
        XCTAssertEqual(spongeBob.manifest.frames(for: .walkRight), [6, 7])
        XCTAssertEqual(spongeBob.manifest.walkFrameDuration, 0.30)
        XCTAssertEqual(spongeBob.manifest.usesPixelArtFiltering, false)
    }

    @MainActor
    func testStatesWithoutArtFallBackToIdleCells() throws {
        let store = CharacterStore()
        let spongeBob = try XCTUnwrap(store.characters.first { $0.id == "spongebob-pixel" })

        // The bundled pack has no art for the habit states, so they reuse the idle cells.
        XCTAssertEqual(spongeBob.manifest.frames(for: .hungry), spongeBob.manifest.frames(for: .idle))
        XCTAssertEqual(spongeBob.manifest.frames(for: .bored), spongeBob.manifest.frames(for: .idle))
    }
}
