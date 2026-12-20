import XCTest
@testable import DesktopPet

final class HabitEngineTests: XCTestCase {
    @MainActor
    func testPlayfulPersonalityDecaysFaster() {
        let store = try! ProfileStore(inMemory: true)
        let playfulProfile = PetProfile(name: "A", personality: .playful)
        let lazyProfile = PetProfile(name: "B", personality: .lazy)

        var playfulInitial = PetState()
        playfulInitial.hunger = 0.9
        var lazyInitial = PetState()
        lazyInitial.hunger = 0.9

        let playfulEngine = HabitEngine(profile: playfulProfile, initialState: playfulInitial, store: store)
        let lazyEngine = HabitEngine(profile: lazyProfile, initialState: lazyInitial, store: store)

        playfulEngine.feed()
        lazyEngine.feed()

        XCTAssertLessThan(playfulEngine.currentState.hunger, lazyEngine.currentState.hunger)
    }

    @MainActor
    func testFeedReducesHunger() {
        let store = try! ProfileStore(inMemory: true)
        let profile = PetProfile(name: "Mimi", personality: .playful)
        var initial = PetState()
        initial.hunger = 0.8
        let engine = HabitEngine(profile: profile, initialState: initial, store: store)
        engine.feed()
        XCTAssertLessThan(engine.currentState.hunger, 0.8)
    }

    @MainActor
    func testSleepIncreasesEnergy() {
        let store = try! ProfileStore(inMemory: true)
        let profile = PetProfile(name: "Mimi", personality: .lazy)
        var initial = PetState()
        initial.energy = 0.2
        let engine = HabitEngine(profile: profile, initialState: initial, store: store)
        engine.putToSleep()
        XCTAssertGreaterThan(engine.currentState.energy, 0.2)
    }

    @MainActor
    func testPlayIncreasesHappiness() {
        let store = try! ProfileStore(inMemory: true)
        let profile = PetProfile(name: "Mimi", personality: .clingy)
        var initial = PetState()
        initial.happiness = 0.2
        let engine = HabitEngine(profile: profile, initialState: initial, store: store)
        engine.play()
        XCTAssertGreaterThan(engine.currentState.happiness, 0.2)
    }

    @MainActor
    func testMoodBecomesHungryWhenStarving() {
        let store = try! ProfileStore(inMemory: true)
        let profile = PetProfile(name: "Mimi", personality: .independent)
        var initial = PetState()
        initial.hunger = 0.9
        initial.energy = 0.5
        initial.happiness = 0.5
        initial.health = 0.5
        let engine = HabitEngine(profile: profile, initialState: initial, store: store)
        engine.evaluate()
        XCTAssertEqual(engine.currentState.mood, .hungry)
    }

    @MainActor
    func testMoodBecomesSleepyWhenTired() {
        let store = try! ProfileStore(inMemory: true)
        let profile = PetProfile(name: "Mimi", personality: .independent)
        var initial = PetState()
        initial.energy = 0.1
        initial.hunger = 0.1
        initial.happiness = 0.5
        initial.health = 0.5
        let engine = HabitEngine(profile: profile, initialState: initial, store: store)
        engine.evaluate()
        XCTAssertEqual(engine.currentState.mood, .sleepy)
    }

    @MainActor
    func testDailyHabitDueAtExactTime() {
        let store = try! ProfileStore(inMemory: true)
        let profile = PetProfile(name: "Mimi", personality: .independent)
        let engine = HabitEngine(profile: profile, store: store)
        let habit = Habit(type: .diet, schedule: .daily(hour: 8, minute: 0))

        var components = DateComponents(year: 2026, month: 6, day: 13, hour: 8, minute: 0)
        let date = Calendar.current.date(from: components)!
        XCTAssertTrue(engine.isHabitDue(habit, at: date))

        components.hour = 9
        let later = Calendar.current.date(from: components)!
        XCTAssertFalse(engine.isHabitDue(habit, at: later))
    }

    @MainActor
    func testIntervalHabitDueAfterHours() {
        let store = try! ProfileStore(inMemory: true)
        let profile = PetProfile(name: "Mimi", personality: .independent)
        var initial = PetState()
        initial.lastPlay = Date().addingTimeInterval(-4 * 3600)
        let engine = HabitEngine(profile: profile, initialState: initial, store: store)
        let habit = Habit(type: .play, schedule: .interval(hours: 4))

        let now = Date()
        XCTAssertTrue(engine.isHabitDue(habit, at: now))

        var laterInitial = PetState()
        laterInitial.lastPlay = Date().addingTimeInterval(-2 * 3600)
        let laterEngine = HabitEngine(profile: profile, initialState: laterInitial, store: store)
        XCTAssertFalse(laterEngine.isHabitDue(habit, at: now))
    }
}
