import XCTest
@testable import DesktopPet

final class AssetBuilderTests: XCTestCase {
    func testBuildAtlasProducesFrames() throws {
        let sourceURL = try TestImageFactory.makePNG(filename: "atlas_input.png")
        let outputDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        addTeardownBlock {
            try? FileManager.default.removeItem(at: sourceURL)
            try? FileManager.default.removeItem(at: outputDir)
        }

        let builder = AssetBuilder()
        let atlas = try builder.buildAtlas(from: sourceURL, outputDirectory: outputDir)

        XCTAssertEqual(atlas.frameNames.count, 5)
        XCTAssertTrue(atlas.frameNames.contains("idle_1"))
        XCTAssertTrue(atlas.frameNames.contains("walk_2"))
        XCTAssertTrue(atlas.states.contains("idle"))
        XCTAssertTrue(atlas.states.contains("walk"))

        for name in atlas.frameNames {
            let fileURL = outputDir.appendingPathComponent("\(name).png")
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Missing frame file: \(name)")
        }
    }
}
