import Foundation

/// The pet keeps hours: lively in the day, yawning and slower in the evening, and late at night,
/// left alone for a while, it dozes off where it stands until someone touches it.
enum DayRhythm {
    enum Part: Equatable { case day, evening, night }

    static func part(of date: Date, calendar: Calendar = .current) -> Part {
        switch calendar.component(.hour, from: date) {
        case 6..<21: return .day
        case 21..<23: return .evening
        default: return .night
        }
    }

    /// Left alone this long at night, it dozes off.
    static let dozeAfter: TimeInterval = 10 * 60

    /// The look it rests in: the one its mood calls for, or asleep, late at night when nobody has
    /// touched it for a while. Only a pet in a good mood dozes off: a hungry one stays awake.
    static func restingState(for mood: PetVisualState, at date: Date, lastTouched: Date, enabled: Bool,
                             calendar: Calendar = .current) -> PetVisualState {
        guard enabled, mood == .idle, part(of: date, calendar: calendar) == .night,
              date.timeIntervalSince(lastTouched) >= dozeAfter else { return mood }
        return .sleepy
    }

    /// How many times longer than in the day it waits before starting something.
    static func restfulness(at date: Date, enabled: Bool, calendar: Calendar = .current) -> Double {
        guard enabled else { return 1 }
        switch part(of: date, calendar: calendar) {
        case .day: return 1
        case .evening: return 1.6
        case .night: return 2.5
        }
    }

    /// The chance that a small thing it does by itself is a yawn.
    static func yawnChance(at date: Date, enabled: Bool, calendar: Calendar = .current) -> Double {
        guard enabled else { return 0.04 }
        switch part(of: date, calendar: calendar) {
        case .day: return 0.04
        case .evening: return 0.3
        case .night: return 0.45
        }
    }
}
