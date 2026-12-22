import AppKit
import Observation

/// One of the slimes on the desktop: what is its own, its settings and its stomach, and the pet that
/// shows it. How it behaves, what it needs and what it sounds like it shares with the others.
@MainActor
@Observable
final class Slime: Identifiable {
    /// The one that was there before there were others. It cannot be let go.
    static let firstID = "first"

    let id: String
    let preferences: PetPreferences
    @ObservationIgnored let stomach: Stomach
    @ObservationIgnored var pet: PetWindowController?
    /// What is in its stomach, for the settings to show: see `refreshMeals`.
    private(set) var meals: [Stomach.Meal] = []

    init(id: String, preferences: PetPreferences, stomach: Stomach) {
        self.id = id
        self.preferences = preferences
        self.stomach = stomach
    }

    var isFirst: Bool { id == Self.firstID }
    func refreshMeals() { if meals != stomach.meals { meals = stomach.meals } }
}

/// The slimes there are. The first is always there; others come and go.
@MainActor
@Observable
final class SlimeRoster {
    /// What new slimes are called and coloured, in turn; the settings offer the same colours.
    static let colours: [(name: String, hex: String)] = [
        ("天蓝", "#7CC4F5"), ("葡萄", "#B49CF2"), ("蜜桃", "#FFA98F"), ("草莓", "#FF94B4"), ("柠檬", "#F7DB6A"),
    ]
    private static let key = "desktoppet.slimes"

    private(set) var slimes: [Slime]
    var first: Slime { slimes[0] }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let stomachs: URL?

    /// `preferences` are the first slime's, and hold what all of them share. `stomachs` is where
    /// what they have eaten is kept.
    init(preferences: PetPreferences, defaults: UserDefaults, stomachs: URL?) {
        self.defaults = defaults
        self.stomachs = stomachs
        slimes = [Slime(id: Slime.firstID, preferences: preferences, stomach: Stomach(root: stomachs))]
        let others = defaults.object(forKey: Self.key) as? [String] ?? []
        slimes += others.map(make)
    }

    subscript(id: String?) -> Slime? { slimes.first { $0.id == id } }

    private func make(_ id: String) -> Slime {
        Slime(id: id, preferences: PetPreferences(defaults: defaults, slime: id, sharing: slimes[0].preferences),
              stomach: Stomach(root: stomachs, owner: id))
    }

    /// Another one, as large as the first and of the colour the fewest have yet.
    @discardableResult
    func add() -> Slime {
        let slime = make(String(UUID().uuidString.prefix(8)))
        let colours = slimes.compactMap(\.preferences.bodyColorHex), names = Set(slimes.compactMap(\.preferences.name))
        func count(_ hex: String) -> Int { colours.filter { $0 == hex }.count }
        // The first of them, where several are as rare.
        let look = Self.colours.min { count($0.hex) < count($1.hex) }!
        slime.preferences.name = names.contains(look.name)
            ? (2...).lazy.map { "\(look.name) \($0)" }.first { !names.contains($0) } : look.name
        slime.preferences.bodyColorHex = look.hex
        slime.preferences.scale = first.preferences.scale
        slime.preferences.opacity = first.preferences.opacity
        slime.preferences.colourDepth = first.preferences.colourDepth
        slimes.append(slime)
        save()
        return slime
    }

    /// Lets one go, with its settings. Its stomach has to have been emptied.
    func remove(_ slime: Slime) {
        guard !slime.isFirst, slime.stomach.isEmpty else { return }
        slimes.removeAll { $0 === slime }
        save()
        slime.preferences.forget()
    }

    private func save() {
        defaults.set(slimes.dropFirst().map(\.id), forKey: Self.key)
    }

    /// Goes on with what each had in its stomach when the app last stopped.
    func resume() {
        let others = Set(slimes.dropFirst().map(\.id))
        for slime in slimes {
            slime.stomach.resume(leaving: others)
            slime.refreshMeals()
        }
    }
}
