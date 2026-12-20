import AppKit
import Foundation

extension PetVisualState {
    /// The resting look for a habit-engine mood.
    /// Packs without art for `hungry` or `bored` play their idle cells instead.
    static func resting(for mood: PetState.Mood) -> PetVisualState {
        switch mood {
        case .happy: return .idle
        case .sleepy: return .sleepy
        case .hungry: return .hungry
        case .bored: return .bored
        case .sick: return .confused
        }
    }
}

/// The things the user can do for the pet, from the menu and from the settings panel.
enum CareAction: String, CaseIterable, Identifiable {
    case feed, play, sleep, groom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feed: return "喂食"
        case .play: return "玩耍"
        case .sleep: return "哄睡"
        case .groom: return "护理"
        }
    }

    var symbol: String {
        switch self {
        case .feed: return "fork.knife"
        case .play: return "party.popper"
        case .sleep: return "moon.zzz"
        case .groom: return "heart"
        }
    }

    /// What floats up from the pet afterwards: an SF Symbol and its colour. The colours are given
    /// explicitly in sRGB: SpriteKit draws dynamic system colours as black.
    var effect: (symbol: String, color: NSColor) {
        switch self {
        case .feed: return ("heart.fill", NSColor(hex: "#FF5A6E")!)
        case .play: return ("sparkle", NSColor(hex: "#FFC53D")!)
        case .sleep: return ("moon.zzz.fill", NSColor(hex: "#8E9BFF")!)
        case .groom: return ("sparkles", NSColor(hex: "#40D6C8")!)
        }
    }

    /// How the pet answers: a short-lived look and how long it lasts.
    var reaction: (state: PetVisualState, duration: TimeInterval) {
        switch self {
        case .feed: return (.happy, 1.0)
        case .play: return (.happy, 1.2)
        case .sleep: return (.sleepy, 1.6)
        case .groom: return (.happy, 1.0)
        }
    }
}
