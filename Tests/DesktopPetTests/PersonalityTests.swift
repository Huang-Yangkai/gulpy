import XCTest
@testable import DesktopPet

final class PersonalityTests: XCTestCase {
    func testPlayfulHasHighestHungerDecay() {
        XCTAssertEqual(Personality.playful.hungerDecayMultiplier, 1.3)
        XCTAssertEqual(Personality.lazy.hungerDecayMultiplier, 0.8)
        XCTAssertEqual(Personality.clingy.hungerDecayMultiplier, 1.0)
        XCTAssertEqual(Personality.independent.hungerDecayMultiplier, 1.0)
    }

    func testLazyHasHighestSleepEnergyGain() {
        XCTAssertEqual(Personality.lazy.sleepEnergyGain, 0.7)
        XCTAssertEqual(Personality.playful.sleepEnergyGain, 0.5)
    }

    func testClingyHasHighestHappinessDecay() {
        let max = Personality.allCases.max { $0.happinessDecayMultiplier < $1.happinessDecayMultiplier }
        XCTAssertEqual(max, .clingy)
    }

    func testAllPersonalitiesHavePositiveGains() {
        for personality in Personality.allCases {
            XCTAssertGreaterThan(personality.playHappinessGain, 0)
            XCTAssertGreaterThan(personality.feedHungerReduction, 0)
            XCTAssertGreaterThan(personality.sleepEnergyGain, 0)
        }
    }
}
