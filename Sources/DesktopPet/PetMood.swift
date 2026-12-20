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
