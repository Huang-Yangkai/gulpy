import AppKit
import XCTest
@testable import DesktopPet

final class BumperTests: XCTestCase {
    /// As many pets as places, on the same ground, each its window's left edge there.
    @MainActor
    private func makePets(at places: [CGFloat], collides: Bool = true, roams: Bool = false) throws -> (Company, [PetWindowController]) {
        let before = PetScene.defaultUsesSlime
        PetScene.defaultUsesSlime = true
        // Put back afterwards, or the classes that run on after this one get slime too.
        addTeardownBlock { @MainActor in PetScene.defaultUsesSlime = before }
        let pets = try places.map { x in
            let preferences = PetPreferences(defaults: MemoryDefaults())
            preferences.collides = collides
            preferences.climbs = false
            preferences.roamingEnabled = roams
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
        for pet in pets { pet.bumper.everyone = { pets } }
        return (company, pets)
    }

    @MainActor
    private func wait(_ seconds: TimeInterval, until met: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !met(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    @MainActor
    private func apart(_ one: PetWindowController, _ other: PetWindowController) -> CGFloat {
        abs(one.bodyFrame.midX - other.bodyFrame.midX) / ((one.bodyFrame.width + other.bodyFrame.width) / 2)
    }

    @MainActor
    func testThrownAtAnotherItStopsAndTheOtherFliesOff() throws {
        let (_, pets) = try makePets(at: [300, 480])
        pets[0].scene.knock(by: 8)
        var closest: CGFloat = 9
        wait(4) { closest = min(closest, apart(pets[0], pets[1])); return false }
        XCTAssertGreaterThan(closest, 0.9, "never inside the other")
        XCTAssertLessThan(pets[0].bodyFrame.midX, pets[1].bodyFrame.midX)
        XCTAssertGreaterThan(pets[1].window.frame.minX, 490)
        XCTAssertEqual(pets[1].home.x, pets[1].window.frame.minX, accuracy: 2, "where it stopped it stays")
    }

    @MainActor
    func testSwitchedOffItGoesStraightThrough() throws {
        let (_, pets) = try makePets(at: [300, 420], collides: false)
        pets[0].scene.knock(by: 9)
        wait(3)
        XCTAssertEqual(pets[1].window.frame.minX, 420, accuracy: 1)
        XCTAssertGreaterThan(pets[0].window.frame.minX, 420, "out on the other side")
    }

    @MainActor
    func testStandingInTheSamePlaceTheyMakeRoom() throws {
        let (_, pets) = try makePets(at: [400, 410])
        wait(12) { apart(pets[0], pets[1]) > 0.92 }
        XCTAssertGreaterThan(apart(pets[0], pets[1]), 0.92)
        wait(2.5)
        let places = pets.map(\.window.frame.minX)
        wait(1.5)
        XCTAssertEqual(pets.map(\.window.frame.minX), places, "and then they stand still")
    }

    @MainActor
    func testOnADifferentLevelTheyDoNotMeet() throws {
        let (_, pets) = try makePets(at: [400, 410])
        pets[1].moveHome(to: CGPoint(x: 410, y: 300 + pets[0].bodyFrame.height))
        wait(2)
        XCTAssertEqual(pets[0].window.frame.minX, 400, accuracy: 1)
    }

    @MainActor
    func testOnAVisitItJumpsOverWhoeverIsInBetween() throws {
        let (company, pets) = try makePets(at: [200, 900, 550], roams: true)
        pets[2].preferences.roamingEnabled = false
        XCTAssertTrue(company.visit(pets[1], pets[0], for: .greet))
        var jumped = false
        wait(30) { jumped = jumped || pets[1].climber.isInTheAir; return company.meeting?.hasMet == true }
        XCTAssertTrue(jumped)
        XCTAssertEqual(company.meeting?.hasMet, true)
        XCTAssertEqual(pets[1].bodyFrame.minX, pets[0].bodyFrame.maxX, accuracy: 6)
        XCTAssertEqual(pets[2].window.frame.minX, 550, accuracy: 15)
        XCTAssertEqual(pets[1].window.frame.minY, 300, accuracy: 1, "back on the ground")
    }

    @MainActor
    func testWithNoRoomBehindItStopsShort() throws {
        let (_, pets) = try makePets(at: [300, 600])
        let width = pets[0].bodyFrame.width, hop = pets[0].window.frame.height * 0.2
        guard case .clear = pets[0].bumper.way(to: 1000, hop: hop) else { return XCTFail("still far off") }
        pets[1].moveHome(to: CGPoint(x: 300 + width, y: 300))
        // To the very place the other one stands in: there is no jumping over to that.
        guard case .blocked = pets[0].bumper.way(to: 300 + width, hop: hop) else { return XCTFail("somebody is in the way") }
        guard case .clear = pets[0].bumper.way(to: 200, hop: hop) else { return XCTFail("nobody is over there") }
        guard case .over(let place) = pets[0].bumper.way(to: 900, hop: hop) else { return XCTFail("there is room behind it") }
        XCTAssertEqual(place, 300 + width * 2, accuracy: width * 0.1)
    }

    @MainActor
    func testThePreferenceIsTheSameForAllAndKept() {
        let defaults = MemoryDefaults()
        XCTAssertTrue(PetPreferences(defaults: defaults).collides)
        PetPreferences(defaults: defaults).collides = false
        XCTAssertFalse(PetPreferences(defaults: defaults).collides)
        XCTAssertFalse(PetPreferences.Key.collides.isOwn)
    }
}
