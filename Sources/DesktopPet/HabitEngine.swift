import Foundation
import Combine

protocol HabitEngineDelegate: AnyObject {
    func habitEngine(_ engine: HabitEngine, didUpdate state: PetState)
    func habitEngine(_ engine: HabitEngine, shouldNotifyFor habit: Habit, state: PetState)
}

@MainActor
final class HabitEngine {
    weak var delegate: HabitEngineDelegate?

    private var state: PetState
    private let profile: PetProfile
    private let store: ProfileStore
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?

    init(
        profile: PetProfile,
        initialState: PetState = PetState(),
        store: ProfileStore = .shared
    ) {
        self.profile = profile
        self.state = initialState
        self.store = store
    }

    var currentState: PetState { state }

    func start() {
        stop()
        evaluate()
        timer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            self?.evaluate()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func evaluate() {
        let now = Date()
        let elapsed = now.timeIntervalSince(state.lastInteraction)

        let personality = profile.personality
        state.hunger = min(1.0, state.hunger + elapsed * 0.05 * personality.hungerDecayMultiplier)
        state.energy = max(0.0, state.energy - elapsed * 0.02 * personality.energyDecayMultiplier)
        state.happiness = max(0.0, state.happiness - elapsed * 0.01 * personality.happinessDecayMultiplier)

        // Health slowly degrades if hungry/sleepy for too long
        if state.hunger > 0.8 || state.energy < 0.2 {
            state.health = max(0.0, state.health - elapsed * 0.005)
        } else {
            state.health = min(1.0, state.health + elapsed * 0.002)
        }

        updateMoodAndActivity()
        checkHabitNotifications(at: now)

        state.lastInteraction = now
        delegate?.habitEngine(self, didUpdate: state)
    }

    func feed() {
        state.hunger = max(0.0, state.hunger - profile.personality.feedHungerReduction)
        state.lastFeed = Date()
        state.lastInteraction = Date()
        evaluate()
    }

    func putToSleep() {
        state.energy = min(1.0, state.energy + profile.personality.sleepEnergyGain)
        state.lastSleep = Date()
        state.lastInteraction = Date()
        evaluate()
    }

    func play() {
        state.happiness = min(1.0, state.happiness + profile.personality.playHappinessGain)
        state.energy = max(0.0, state.energy - 0.1)
        state.hunger = min(1.0, state.hunger + 0.05)
        state.lastPlay = Date()
        state.lastInteraction = Date()
        evaluate()
    }

    func care() {
        state.health = min(1.0, state.health + 0.3)
        state.happiness = min(1.0, state.happiness + 0.1)
        state.lastCare = Date()
        state.lastInteraction = Date()
        evaluate()
    }

    private func updateMoodAndActivity() {
        if state.health < 0.3 {
            state.mood = .sick
            state.activity = .idle
        } else if state.hunger > 0.7 {
            state.mood = .hungry
            state.activity = .idle
        } else if state.energy < 0.3 {
            state.mood = .sleepy
            state.activity = .sleeping
        } else if state.happiness < 0.3 {
            state.mood = .bored
            state.activity = .idle
        } else {
            state.mood = .happy
            state.activity = .idle
        }
    }

    private func checkHabitNotifications(at date: Date) {
        let habits = store.fetchHabits().filter(\.reminderEnabled)
        for habit in habits {
            if isHabitDue(habit, at: date) {
                delegate?.habitEngine(self, shouldNotifyFor: habit, state: state)
            }
        }
    }

    func isHabitDue(_ habit: Habit, at date: Date) -> Bool {
        let calendar = Calendar.current
        switch habit.schedule.frequency {
        case .daily:
            guard let hour = habit.schedule.dailyHour, let minute = habit.schedule.dailyMinute else { return false }
            let components = calendar.dateComponents([.hour, .minute], from: date)
            return components.hour == hour && components.minute == minute
        case .weekly:
            guard let day = habit.schedule.weeklyDay, let hour = habit.schedule.dailyHour, let minute = habit.schedule.dailyMinute else { return false }
            let weekday = calendar.component(.weekday, from: date)
            let components = calendar.dateComponents([.hour, .minute], from: date)
            return weekday == day && components.hour == hour && components.minute == minute
        case .interval:
            guard let hours = habit.schedule.intervalHours else { return false }
            let last: Date
            switch habit.type {
            case .diet: last = state.lastFeed ?? habit.createdAt
            case .sleep: last = state.lastSleep ?? habit.createdAt
            case .play: last = state.lastPlay ?? habit.createdAt
            case .care: last = state.lastCare ?? habit.createdAt
            }
            return date.timeIntervalSince(last) >= hours * 3600
        }
    }
}
