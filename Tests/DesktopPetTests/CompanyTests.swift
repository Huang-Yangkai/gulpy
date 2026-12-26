import AppKit
import XCTest
@testable import DesktopPet

final class CompanyTests: XCTestCase {
    /// As many pets as places, on the same ground, each its window's left edge there.
    @MainActor
    private func makeCompany(at places: [CGFloat], visits: Bool = true) throws -> (Company, [PetWindowController]) {
        let before = PetScene.defaultUsesSlime
        PetScene.defaultUsesSlime = true
        // Put back afterwards, or the classes that run on after this one get slime too.
        addTeardownBlock { @MainActor in PetScene.defaultUsesSlime = before }
        let pets = try places.map { x in
            let preferences = PetPreferences(defaults: MemoryDefaults())
            preferences.visits = visits
            let pet = try PetWindowController(character: try XCTUnwrap(CharacterStore().active), preferences: preferences)
            pet.screenCaptureAllowed = { true }
            pet.requestScreenCapture = { XCTFail("a test must not put up the system's prompt") }
            pet.show()
            pet.moveHome(to: CGPoint(x: x, y: 300))
            addTeardownBlock { @MainActor in pet.dismiss() }
            return pet
        }
        let company = Company()
        company.pets = { pets }
        for pet in pets { pet.nearestPet = { company.nearest(to: $0) } }
        return (company, pets)
    }

    @MainActor
    private func wait(_ seconds: TimeInterval, until met: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !met(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    @MainActor
    func testItStandsRightBesideTheOther() throws {
        let (company, pets) = try makeCompany(at: [300, 700])
        let spot = try XCTUnwrap(company.spot(for: pets[1], beside: pets[0]))
        let width = pets[0].bodyFrame.width
        XCTAssertEqual(spot, 300 + width, accuracy: 1.5, "on the side it comes from, touching")

        pets[1].moveHome(to: CGPoint(x: 700, y: 500))
        XCTAssertNil(company.spot(for: pets[1], beside: pets[0]), "not on the same ground")
    }

    @MainActor
    func testItGoesToTheOtherSideIfSomeoneIsInTheWay() throws {
        let (company, pets) = try makeCompany(at: [400, 800, 520])
        let spot = try XCTUnwrap(company.spot(for: pets[1], beside: pets[0]))
        XCTAssertLessThan(spot, 400)
    }

    @MainActor
    func testAVisitIsPaidAndTheGuestGoesHome() throws {
        let (company, pets) = try makeCompany(at: [300, 560])
        XCTAssertTrue(company.visit(pets[1], pets[0], for: .greet))
        XCTAssertFalse(company.visit(pets[1], pets[0], for: .greet), "one visit at a time")
        wait(20) { company.meeting?.hasMet == true }
        XCTAssertEqual(company.meeting?.hasMet, true)
        XCTAssertEqual(pets[1].bodyFrame.minX, pets[0].bodyFrame.maxX, accuracy: 6)
        wait(12) { company.meeting == nil }
        XCTAssertNil(company.meeting)
        XCTAssertGreaterThan(company.quietUntil, Date(), "and then there is quiet for a while")
        wait(20) { abs(pets[1].window.frame.minX - 560) < 20 }
        XCTAssertEqual(pets[1].window.frame.minX, 560, accuracy: 20)
        XCTAssertEqual(pets[0].window.frame.minX, 300, accuracy: 2, "the one visited stays where it is")
    }

    @MainActor
    func testPickingOneUpEndsTheVisit() throws {
        let (company, pets) = try makeCompany(at: [300, 560])
        XCTAssertTrue(company.visit(pets[1], pets[0], for: .nap))
        pets[0].spriteView.onDragBegan?(CGPoint(x: 100, y: 60))
        XCTAssertNil(company.meeting)
        XCTAssertNil(pets[0].meeting)
        XCTAssertNil(pets[1].meeting)
        XCTAssertTrue(pets[0].scene.isCarried)
        pets[0].spriteView.onDragEnded?()
    }

    @MainActor
    func testNobodyVisitsWhenTheyAreNotTo() throws {
        let (company, pets) = try makeCompany(at: [300, 560], visits: false)
        XCTAssertFalse(company.visit(pets[1], pets[0], for: .greet))
        pets.forEach { $0.preferences.visits = true }
        company.chance = { 0 }
        pets[0].preferences.roamingEnabled = false
        XCTAssertFalse(company.seek(pets[1]), "one that is to stay put is left in peace")
        pets[0].preferences.roamingEnabled = true
        XCTAssertTrue(company.seek(pets[1]))
    }

    /// Their windows are larger than they are: the one that gets the file has to be the one it was
    /// held out to, for they may do quite different things with it.
    @MainActor
    func testAFileGoesToTheOneItIsHeldOutTo() throws {
        let (company, pets) = try makeCompany(at: [300, 440])
        var eaten: [Int] = []
        for (index, pet) in pets.enumerated() {
            pet.hasRoomForFiles = { true }
            pet.onFilesOffered = { _ in true }
            pet.onFilesDropped = { _, _ in eaten.append(index); return true }
        }
        let body = pets[0].bodyFrame, place = CGPoint(x: body.maxX - 12, y: body.minY + 20)
        XCTAssertTrue(pets[1].window.frame.contains(place), "over the first one's body, but in the other's window too")
        XCTAssertTrue(company.nearest(to: place) === pets[0])
        XCTAssertEqual(pets[1].spriteView.onFilesDropped?([URL(fileURLWithPath: "/tmp/x")], pets[1].window.convertPoint(fromScreen: place)), true)
        XCTAssertEqual(eaten, [0])

        for pet in pets { pet.updateFood(at: 100, pointer: place, dragging: true) }
        XCTAssertEqual(pets[0].food, .near)
        XCTAssertEqual(pets[1].food, .seen, "it looks on, with its mouth shut")
        for pet in pets { pet.updateFood(at: 101, pointer: place, dragging: false); pet.updateFood(at: 102, pointer: place, dragging: false) }
    }

    @MainActor
    func testTheHatSitsLowerOnASleepingOne() throws {
        let (_, pets) = try makeCompany(at: [300])
        XCTAssertEqual(pets[0].scene.headShare, 1, accuracy: 0.05)
        pets[0].scene.setState(.sleepy)
        XCTAssertEqual(pets[0].scene.headShare, 0.85, accuracy: 0.05)
    }
}

extension CompanyTests {
    @MainActor
    func testTheMoreThereAreTheLongerEachWaits() {
        XCTAssertEqual(PetWindowController.patience(among: 1), 1, "one by itself is as lively as ever")
        XCTAssertEqual(PetWindowController.patience(among: 3), 2.5)
    }
}

/// Drawing the glass again when it would come out the same is what most of the work went into.
final class GlassSkippingTests: XCTestCase {
    func testOnlyWhatCanBeSeenIsDrawnAgain() {
        func picture(height: CGFloat = 100, x: CGFloat = 0, node: Float = 0, cell: Int = 0, tint: Float = 0) -> WindowServerGlassView.Picture {
            var look = GlassRenderer.Look()
            look.tint = SIMD3(tint, 0, 0)
            return .init(pose: GlassPose(grid: [SIMD4(node, 0, 0, 0)], cell: cell, origin: CGPoint(x: x, y: 0), xAxis: CGVector(dx: 100, dy: 0),
                                         yAxis: CGVector(dx: 0, dy: height), body: CGRect(x: 0, y: 0, width: 1, height: 1)), look: look, lens: nil)
        }
        let shown = picture()
        XCTAssertTrue(shown.looksLike(picture(height: 100.1)), "a breath too slight to see")
        XCTAssertFalse(shown.looksLike(picture(height: 100.3)))
        XCTAssertFalse(shown.looksLike(picture(x: 1)))
        XCTAssertFalse(shown.looksLike(picture(node: 0.001)), "the shape itself has changed")
        XCTAssertFalse(shown.looksLike(picture(cell: 1)))
        XCTAssertFalse(shown.looksLike(picture(tint: 0.5)))
    }
}
