import Foundation

public enum Personality: String, Codable, CaseIterable, Identifiable {
    case playful    // 活泼：饿得快、精力恢复快、需要多玩耍
    case lazy       // 慵懒：饿得慢、精力掉得慢、容易困
    case clingy     // 黏人： happiness 掉得快，互动收益高
    case independent // 独立： happiness 掉得慢，互动收益一般

    public     var id: String { rawValue }

    var displayName: String {
        switch self {
        case .playful: return "活泼"
        case .lazy: return "慵懒"
        case .clingy: return "黏人"
        case .independent: return "独立"
        }
    }

    /// 饥饿衰减系数（越大饿得越快）
    var hungerDecayMultiplier: Double {
        switch self {
        case .playful: return 1.3
        case .lazy: return 0.8
        case .clingy: return 1.0
        case .independent: return 1.0
        }
    }

    /// 精力衰减系数（越大精力掉得越快）
    var energyDecayMultiplier: Double {
        switch self {
        case .playful: return 1.2
        case .lazy: return 0.7
        case .clingy: return 1.0
        case .independent: return 0.9
        }
    }

    /// 心情衰减系数（越大越容易无聊）
    var happinessDecayMultiplier: Double {
        switch self {
        case .playful: return 1.1
        case .lazy: return 0.9
        case .clingy: return 1.4
        case .independent: return 0.7
        }
    }

    /// 玩耍带来的心情收益
    var playHappinessGain: Double {
        switch self {
        case .playful: return 0.4
        case .lazy: return 0.2
        case .clingy: return 0.5
        case .independent: return 0.25
        }
    }

    /// 喂食后的饥饿恢复量
    var feedHungerReduction: Double {
        switch self {
        case .playful: return 0.6
        case .lazy: return 0.5
        case .clingy: return 0.5
        case .independent: return 0.5
        }
    }

    /// 睡眠后的精力恢复量
    var sleepEnergyGain: Double {
        switch self {
        case .playful: return 0.5
        case .lazy: return 0.7
        case .clingy: return 0.5
        case .independent: return 0.5
        }
    }
}
