import XCTest
@testable import DesktopPet

final class LocalSegmenterTests: XCTestCase {
    func testSegmenterThrowsForMissingFile() async {
        let segmenter = LocalSegmenter()
        let url = URL(fileURLWithPath: "/nonexistent/image.png")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: output)
        }

        do {
            _ = try await segmenter.segmentPet(from: url, outputDirectory: output)
            XCTFail("Expected error for missing file")
        } catch let error as SegmentationError {
            XCTAssertEqual(error, .cgImageCreationFailed)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }
}
