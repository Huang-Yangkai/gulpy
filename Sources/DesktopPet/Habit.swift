import Foundation
import SwiftData

enum HabitType: String, Codable, CaseIterable, Identifiable {
    case diet
    case sleep
    case play
    case care

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .diet: return "饮食"
        case .sleep: return "作息"
        case .play: return "玩耍"
        case .care: return "护理"
        }
    }

    var defaultTitle: String {
        switch self {
        case .diet: return "喂食"
        case .sleep: return "睡觉"
        case .play: return "玩耍"
        case .care: return "护理"
        }
    }
}

enum ScheduleFrequency: String, Codable, CaseIterable, Identifiable {
    case daily
    case weekly
    case interval

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .daily: return "每天"
        case .weekly: return "每周"
        case .interval: return "间隔"
        }
    }
}

struct Schedule: Codable, Equatable {
    var frequency: ScheduleFrequency
    var dailyHour: Int?       // hour for daily/weekly
    var dailyMinute: Int?     // minute for daily/weekly
    var weeklyDay: Int?       // 1 = Sunday ... 7 = Saturday
    var intervalHours: Double? // for interval

    static func daily(hour: Int, minute: Int) -> Schedule {
        Schedule(frequency: .daily, dailyHour: hour, dailyMinute: minute, weeklyDay: nil, intervalHours: nil)
    }

    static func weekly(day: Int, hour: Int, minute: Int) -> Schedule {
        Schedule(frequency: .weekly, dailyHour: hour, dailyMinute: minute, weeklyDay: day, intervalHours: nil)
    }

    static func interval(hours: Double) -> Schedule {
        Schedule(frequency: .interval, dailyHour: nil, dailyMinute: nil, weeklyDay: nil, intervalHours: hours)
    }
}

@Model
final class Habit {
    @Attribute(.unique) var id: UUID
    var type: HabitType
    var title: String
    var schedule: Schedule
    var reminderEnabled: Bool
    var reminderOffset: TimeInterval
    var createdAt: Date

    init(
        id: UUID = UUID(),
        type: HabitType,
        title: String? = nil,
        schedule: Schedule,
        reminderEnabled: Bool = true,
        reminderOffset: TimeInterval = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.type = type
        self.title = title ?? type.defaultTitle
        self.schedule = schedule
        self.reminderEnabled = reminderEnabled
        self.reminderOffset = reminderOffset
        self.createdAt = createdAt
    }
}
