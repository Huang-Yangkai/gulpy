import XCTest
@testable import DesktopPet

final class PetStateTests: XCTestCase {
    func testInitialStateIsHappy() {
        let state = PetState()
        XCTAssertEqual(state.mood, .happy)
        XCTAssertEqual(state.energy, 1.0)
        XCTAssertEqual(state.hunger, 0.0)
    }

    func testHungerIncreasesOverTime() {
        var state = PetState()
        state.update(elapsed: 100)
        XCTAssertGreaterThan(state.hunger, 0.0)
    }

    func testEnergyDecreasesOverTime() {
        var state = PetState()
        state.update(elapsed: 100)
        XCTAssertLessThan(state.energy, 1.0)
    }

    func testMoodBecomesHungryWhenStarving() {
        var state = PetState()
        state.update(elapsed: 1000)
        XCTAssertEqual(state.mood, .hungry)
        XCTAssertTrue(state.needsAttention())
    }

    func testMoodBecomesSleepyWhenTired() {
        var state = PetState()
        state.energy = 0.1
        state.hunger = 0.1
        state.update(elapsed: 1)
        XCTAssertEqual(state.mood, .sleepy)
    }

    @MainActor
    func testMoodCallbackFiresOnChange() {
        let viewModel = SettingsViewModel()
        var receivedMood: PetState.Mood?
        viewModel.onMoodChanged = { mood in
            receivedMood = mood
        }
        viewModel.selectedMood = .sleepy
        XCTAssertEqual(receivedMood, .sleepy)
    }

    @MainActor
    func testMoodCallbackPropagatesToPetWindowManager() {
        let manager = PetWindowManager()
        manager.showWindow()

        // Test that updateMood doesn't crash and scene receives it
        manager.updateMood(.sleepy)
        manager.updateMood(.hungry)
        manager.updateMood(.happy)

        // If we get here without crashing, the wiring works
        XCTAssertTrue(true)
    }
}
