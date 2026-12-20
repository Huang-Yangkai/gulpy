import Foundation

struct PetState: Codable, Equatable {
    enum Mood: String, Codable, CaseIterable, Identifiable {
        case happy
        case sleepy
        case hungry
        case bored
        case sick

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .happy: return "开心"
            case .sleepy: return "困倦"
            case .hungry: return "饿了"
            case .bored: return "无聊"
            case .sick: return "不舒服"
            }
        }
    }

    enum Activity: String, Codable, CaseIterable, Identifiable {
        case idle
        case sleeping
        case eating
        case playing
        case walking
        case hiding

        var id: String { rawValue }
    }

    var mood: Mood = .happy
    var activity: Activity = .idle
    var hunger: Double = 0.0        // 0 = full, 1 = starving
    var energy: Double = 1.0        // 0 = exhausted, 1 = full
    var happiness: Double = 0.5     // 0 = depressed, 1 = ecstatic
    var health: Double = 1.0        // 0 = sick, 1 = healthy
    var lastInteraction: Date = Date()
    var lastFeed: Date? = nil
    var lastSleep: Date? = nil
    var lastPlay: Date? = nil
    var lastCare: Date? = nil

    mutating func update(elapsed: TimeInterval) {
        hunger = min(1.0, hunger + elapsed * 0.05)
        energy = max(0.0, energy - elapsed * 0.02)
        happiness = max(0.0, happiness - elapsed * 0.01)

        if health < 0.3 {
            mood = .sick
        } else if hunger > 0.7 {
            mood = .hungry
        } else if energy < 0.3 {
            mood = .sleepy
        } else if happiness < 0.3 {
            mood = .bored
        } else {
            mood = .happy
        }
    }

    func needsAttention() -> Bool {
        mood == .hungry || mood == .sleepy || mood == .bored || mood == .sick
    }
}
