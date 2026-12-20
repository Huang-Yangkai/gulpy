import AppKit
import XCTest
@testable import DesktopPet

final class StatusBarIconTests: XCTestCase {
    @MainActor
    func testLoadsATemplateImageWithSharpVariants() throws {
        let image = try XCTUnwrap(StatusBarIcon.load())

        XCTAssertTrue(image.isTemplate, "the menu bar has to be able to recolour it")
        XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
        XCTAssertEqual(image.representations.count, 3, "one bitmap per scale, for standard and Retina screens")
    }
}
