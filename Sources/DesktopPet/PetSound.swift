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
@MainActor
enum PetSoundPlayer {
    private static var loaded: [PetSound: AVAudioPlayer] = [:]
    private static var isWarmingUp = false

    /// The sound itself, loaded once and kept.
    static func load(_ sound: PetSound) -> AVAudioPlayer? {
        if let cached = loaded[sound] { return cached }
        guard let player = makePlayer(sound) else { return nil }
        loaded[sound] = player
        return player
    }

    /// Loads every sound on a background thread, so that none of them holds up the pet when it is
    /// first played. The first sound ever played sets up the whole audio system, which took the
    /// main thread about a tenth of a second, right as the pet was poked or picked up; each further
    /// sound took a few hundredths more.
    static func warmUp() {
        guard !isWarmingUp, loaded.count < PetSound.allCases.count else { return }
        isWarmingUp = true
        Task.detached(priority: .utility) {
            let players = PreparedPlayers(PetSound.allCases.compactMap { sound in makePlayer(sound).map { (sound, $0) } })
            // Starting to play for the first time loads the system's mixer as well, a few hundredths
            // of a second more. A throwaway player does that here, without a sound: it is silent,
            // stopped at once, and the players that are kept are not touched.
            if let primer = makePlayer(.squish) {
                primer.volume = 0
                primer.play()
                primer.stop()
            }
            await MainActor.run {
                // A sound played meanwhile was loaded on the spot; that one is kept.
                for (sound, player) in players.list where loaded[sound] == nil { loaded[sound] = player }
                isWarmingUp = false
            }
        }
    }

    /// A player made and prepared on whatever thread calls it; it is only handed over afterwards.
    private nonisolated static func makePlayer(_ sound: PetSound) -> AVAudioPlayer? {
        guard let url = Bundle.module.url(forResource: sound.rawValue, withExtension: "wav", subdirectory: "Resources/Sounds"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.enableRate = true
        player.prepareToPlay()
        return player
    }

    /// Players made on the background thread, passed to the main one once; nothing else touches them.
    private struct PreparedPlayers: @unchecked Sendable {
        let list: [(PetSound, AVAudioPlayer)]
        init(_ list: [(PetSound, AVAudioPlayer)]) { self.list = list }
    }

    /// `volume` goes from 0 to 1.
    static func play(_ sound: PetSound, volume: Double) {
        guard let player = load(sound) else { return }
        // Never quite the same twice: a little faster or slower each time, which shifts the pitch too.
        player.rate = Float(0.94 + Double.random(in: 0...0.12))
        player.volume = Float(min(max(volume, 0), 1))
        player.currentTime = 0
        player.play()
    }
}
