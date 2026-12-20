import AppKit
import XCTest
@testable import DesktopPet

final class CharacterPackComposerTests: XCTestCase {
    func testPackIsValidAndCoversEveryState() throws {
        let sourceURL = try TestImageFactory.makePNG(filename: "pack_input.png")
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        addTeardownBlock {
            try? FileManager.default.removeItem(at: sourceURL)
            try? FileManager.default.removeItem(at: workDir)
        }

        let atlas = try AssetBuilder().buildAtlas(from: sourceURL, outputDirectory: workDir)
        let packDirectory = workDir.appendingPathComponent("Character", isDirectory: true)
        try CharacterPackComposer.writePack(
            id: "custom-test",
            name: "测试宠物",
            framesIn: atlas.directory,
            to: packDirectory
        )

        let character = try CharacterStore.loadCharacter(at: packDirectory, bundled: false)
        XCTAssertEqual(character.id, "custom-test")
        XCTAssertEqual(character.manifest.displayName, "测试宠物")
        XCTAssertEqual(character.manifest.usesPixelArtFiltering, false)
        for state in PetVisualState.allCases {
            XCTAssertFalse(character.manifest.frames(for: state).isEmpty, "no cells for \(state)")
        }

        // 4×2 cells of 120×120 px each.
        let sheet = try XCTUnwrap(NSImage(contentsOf: character.spriteSheetURL))
        XCTAssertEqual(sheet.size, NSSize(width: 480, height: 240))
    }
}
