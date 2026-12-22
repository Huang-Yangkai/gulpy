import Foundation
import Combine

/// How fast the pet's needs change, in units per hour on the 0…1 scales.
/// Personality multipliers apply on top of these; tune the feel of the game here.
enum Pacing {
    /// Full → the hungry line (0.7) in about 5.6 hours.
    static let hungerPerHour: Double = 0.125
    /// Rested → the sleepy line (0.3) in about 12 hours.
    static let energyPerHour: Double = 0.06
    /// Content (0.5) → the bored line (0.3) in about 4 hours.
    static let happinessPerHour: Double = 0.05
    /// Neglected → the sick line (0.3) in about a day; about a day to recover as well.
    static let healthLossPerHour: Double = 0.03
    static let healthGainPerHour: Double = 0.03

    static func perSecond(_ perHour: Double) -> Double { perHour / 3600 }
}

@MainActor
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
    private let preferences: PetPreferences
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?

    init(
        profile: PetProfile,
        initialState: PetState = PetState(),
        store: ProfileStore? = nil,
        preferences: PetPreferences? = nil
    ) {
        self.profile = profile
        self.state = initialState
        self.store = store ?? .shared
        self.preferences = preferences ?? .shared
    }

    var currentState: PetState { state }

    /// Whatever the user picked in settings; otherwise the pet's own nature.
    private var personality: Personality { preferences.personality ?? profile.personality }

    func start() {
        stop()
        evaluate()
        let timer = Timer(timeInterval: 60.0, repeats: true) { [weak self] _ in
            self?.evaluate()
        }
        // `.common` keeps the clock ticking while a menu or panel is in use.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func evaluate() {
        let now = Date()
        guard preferences.careEnabled else {
            // Without needs it is always content. What they were is kept as it is, for when they are
            // wanted again: the time in between does not count.
            state.mood = .happy
            state.activity = .idle
            state.lastInteraction = now
            checkHabitNotifications(at: now)
            delegate?.habitEngine(self, didUpdate: state)
            return
        }
        let elapsed = now.timeIntervalSince(state.lastInteraction)

        let personality = self.personality
        // "How fast needs grow" in the settings scales everything together.
        let needsRate = preferences.needsRate
        state.hunger = min(1.0, state.hunger
            + elapsed * needsRate * Pacing.perSecond(Pacing.hungerPerHour) * personality.hungerDecayMultiplier)
        state.energy = max(0.0, state.energy
            - elapsed * needsRate * Pacing.perSecond(Pacing.energyPerHour) * personality.energyDecayMultiplier)
        state.happiness = max(0.0, state.happiness
            - elapsed * needsRate * Pacing.perSecond(Pacing.happinessPerHour) * personality.happinessDecayMultiplier)

        // Health slowly degrades if hungry/sleepy for too long
        if state.hunger > 0.8 || state.energy < 0.2 {
            state.health = max(0.0, state.health
                - elapsed * needsRate * Pacing.perSecond(Pacing.healthLossPerHour))
        } else {
            state.health = min(1.0, state.health
                + elapsed * needsRate * Pacing.perSecond(Pacing.healthGainPerHour))
        }

        updateMoodAndActivity()
        checkHabitNotifications(at: now)

        state.lastInteraction = now
        delegate?.habitEngine(self, didUpdate: state)
    }

    func feed() {
        guard preferences.careEnabled else { return }
        state.hunger = max(0.0, state.hunger - personality.feedHungerReduction)
        state.lastFeed = Date()
        state.lastInteraction = Date()
        evaluate()
    }

    func putToSleep() {
        guard preferences.careEnabled else { return }
        state.energy = min(1.0, state.energy + personality.sleepEnergyGain)
        state.lastSleep = Date()
        state.lastInteraction = Date()
        evaluate()
    }

    func play() {
        guard preferences.careEnabled else { return }
        state.happiness = min(1.0, state.happiness + personality.playHappinessGain)
        state.energy = max(0.0, state.energy - 0.1)
        state.hunger = min(1.0, state.hunger + 0.05)
        state.lastPlay = Date()
        state.lastInteraction = Date()
        evaluate()
    }

    /// Stroked by hand: a little happier for it, much less than for a game.
    func pet() {
        guard preferences.careEnabled else { return }
        state.happiness = min(1.0, state.happiness + 0.04)
        state.lastInteraction = Date()
        evaluate()
    }

    func care() {
        guard preferences.careEnabled else { return }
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
