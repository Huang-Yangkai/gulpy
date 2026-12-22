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

    @MainActor
    func testNeedsBarelyMoveInTenMinutes() {
        let store = try! ProfileStore(inMemory: true)
        var initial = PetState()
        initial.lastInteraction = Date().addingTimeInterval(-10 * 60)
        // The most demanding personality: if it is fine, the others are too.
        let engine = HabitEngine(
            profile: PetProfile(name: "Mimi", personality: .playful),
            initialState: initial,
            store: store
        )

        engine.evaluate()

        XCTAssertEqual(engine.currentState.mood, .happy)
        XCTAssertLessThan(engine.currentState.hunger, 0.05)
        XCTAssertGreaterThan(engine.currentState.energy, 0.95)
    }

    @MainActor
    func testNeedsBuildUpOverADay() {
        let store = try! ProfileStore(inMemory: true)
        var initial = PetState()
        initial.lastInteraction = Date().addingTimeInterval(-16 * 3600)
        let engine = HabitEngine(
            profile: PetProfile(name: "Mimi", personality: .independent),
            initialState: initial,
            store: store
        )

        engine.evaluate()

        XCTAssertEqual(engine.currentState.mood, .hungry)
        XCTAssertLessThan(engine.currentState.energy, 0.3)
    }

    @MainActor
    func testCaringForThePetCheersItUp() {
        let store = try! ProfileStore(inMemory: true)
        var initial = PetState()
        initial.hunger = 0.9
        let engine = HabitEngine(
            profile: PetProfile(name: "Mimi", personality: .independent),
            initialState: initial,
            store: store
        )
        // The mood is only recomputed when the engine evaluates.
        engine.evaluate()
        XCTAssertEqual(engine.currentState.mood, .hungry)

        engine.feed()

        XCTAssertNotEqual(engine.currentState.mood, .hungry)
    }

    @MainActor
    func testNeedsRateFromSettingsScalesEverything() {
        let store = try! ProfileStore(inMemory: true)
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.needsRate = 2
        var initial = PetState()
        initial.lastInteraction = Date().addingTimeInterval(-3600)
        let engine = HabitEngine(
            profile: PetProfile(name: "Mimi", personality: .independent),
            initialState: initial,
            store: store,
            preferences: preferences
        )

        engine.evaluate()

        // One hour at double speed: 2 × 0.125 of hunger.
        XCTAssertEqual(engine.currentState.hunger, 0.25, accuracy: 0.001)
        XCTAssertEqual(engine.currentState.energy, 1 - 2 * 0.06 * 0.9, accuracy: 0.001)
    }

    @MainActor
    func testWithoutCareItHasNoNeedsAndTheyWaitWhereTheyWere() {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        XCTAssertTrue(preferences.careEnabled, "as it always was, until switched off")
        preferences.careEnabled = false
        var initial = PetState()
        initial.hunger = 0.9
        initial.lastInteraction = Date().addingTimeInterval(-24 * 3600)
        let engine = HabitEngine(profile: PetProfile(name: "Mimi", personality: .independent), initialState: initial,
                                 store: try! ProfileStore(inMemory: true), preferences: preferences)
        engine.evaluate()
        engine.play()
        XCTAssertEqual(engine.currentState.mood, .happy)
        XCTAssertEqual(engine.currentState.hunger, 0.9, "a day has gone by, and a game")
        XCTAssertEqual(engine.currentState.energy, 1)

        preferences.careEnabled = true
        engine.evaluate()
        XCTAssertEqual(engine.currentState.mood, .hungry)
        XCTAssertEqual(engine.currentState.hunger, 0.9, accuracy: 0.001, "the time without does not count")
    }

    @MainActor
    func testPersonalityChosenInSettingsWins() {
        let store = try! ProfileStore(inMemory: true)
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.personality = .lazy
        var initial = PetState()
        initial.hunger = 0.9
        // The pet's own nature is playful (fills up by 0.6); settings say lazy (0.5).
        let engine = HabitEngine(
            profile: PetProfile(name: "Mimi", personality: .playful),
            initialState: initial,
            store: store,
            preferences: preferences
        )

        engine.feed()

        XCTAssertEqual(engine.currentState.hunger, 0.4, accuracy: 0.001)
    }
}
