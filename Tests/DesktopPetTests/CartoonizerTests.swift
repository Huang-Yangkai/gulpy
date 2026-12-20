import XCTest
@testable import DesktopPet

final class CartoonizerTests: XCTestCase {
    func testLocalFilterProducesOutput() async throws {
        let sourceURL = try TestImageFactory.makePNG(
            color: CGColor(red: 0, green: 1, blue: 0, alpha: 1),
            filename: "cartoon_input.png"
        )
        addTeardownBlock {
            try? FileManager.default.removeItem(at: sourceURL)
        }

        let cartoonizer = Cartoonizer()
        let output = try await cartoonizer.cartoonize(sourceURL, mode: .local)

        addTeardownBlock {
            try? FileManager.default.removeItem(at: output)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))

        guard let source = CGImageSourceCreateWithURL(output as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            XCTFail("Output is not a valid image")
            return
        }
        XCTAssertEqual(image.width, 100)
        XCTAssertEqual(image.height, 100)
    }
}
