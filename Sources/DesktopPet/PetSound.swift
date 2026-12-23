import AVFoundation

/// The sounds the pet can make. The files are made by scripts/art/make_sounds.py.
public enum PetSound: String, CaseIterable {
    /// A finger pushed into it.
    case squish
    /// Picked up.
    case lift
    /// Set down again.
    case land
    /// Fed, played with or groomed.
    case happy
    /// Put to sleep.
    case sleep
}

/// Plays them. Kept apart from the pet engine, which only asks for a sound by name.
///
/// All of it happens on a queue of its own. Setting up the audio system takes a tenth of a second,
/// and starting a sound took 20 to 100 ms even later on, whenever the speakers had gone to sleep:
/// on the main thread that held up the pet just as it was picked up.
enum PetSoundPlayer {
    private static let queue = DispatchQueue(label: "desktoppet.sounds", qos: .userInitiated)
    /// Only touched on `queue`.
    nonisolated(unsafe) private static var loaded: [PetSound: AVAudioPlayer] = [:]
    nonisolated(unsafe) private static var isPrimed = false

    /// How long a sound is, or `nil` if it is missing.
    static func duration(of sound: PetSound) -> TimeInterval? { queue.sync { load(sound)?.duration } }

    /// The sound itself, loaded once and kept.
    private static func load(_ sound: PetSound) -> AVAudioPlayer? {
        if let cached = loaded[sound] { return cached }
        guard let url = Bundle.module.url(forResource: sound.rawValue, withExtension: "wav", subdirectory: "Resources/Sounds"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.enableRate = true
        player.prepareToPlay()
        loaded[sound] = player
        return player
    }

    /// Loads every sound, so that the first one played comes at once.
    static func warmUp() {
        queue.async {
            for sound in PetSound.allCases { _ = load(sound) }
            // Starting to play for the first time loads the system's mixer as well: done here,
            // without a sound.
            guard !isPrimed, let primer = load(.squish) else { return }
            isPrimed = true
            primer.volume = 0
            primer.play()
            primer.stop()
        }
    }

    /// `volume` goes from 0 to 1.
    static func play(_ sound: PetSound, volume: Double) {
        queue.async {
            guard let player = load(sound) else { return }
            // Never quite the same twice: a little faster or slower each time, which shifts the pitch too.
            player.rate = Float(0.94 + Double.random(in: 0...0.12))
            player.volume = Float(min(max(volume, 0), 1))
            player.currentTime = 0
            player.play()
        }
    }
}
