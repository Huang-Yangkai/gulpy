import AppKit
import XCTest
@testable import DesktopPet

final class MacSenseTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func testTheBattery() {
        var feelings = MacFeelings()
        func take(_ battery: Double?, _ plugged: Bool = false) -> [MacFeelings.Event] { feelings.take(MacReading(battery: battery, isPluggedIn: plugged), at: start) }
        XCTAssertEqual(take(nil, true), [], "a Mac without a battery")
        XCTAssertEqual(take(0.21), [])
        XCTAssertEqual(take(0.20), [.low])
        XCTAssertEqual(take(0.19), [], "told once")
        XCTAssertEqual(take(0.22), [], "no wavering on the brink")
        XCTAssertTrue(feelings.isLow)
        XCTAssertEqual(take(0.10), [.veryLow])
        XCTAssertEqual(take(0.10, true), [.pluggedIn])
        XCTAssertFalse(feelings.isLow)
        XCTAssertEqual(take(0.5, true), [])
        XCTAssertEqual(take(0.08), [.veryLow], "one warning, the stronger one")
    }

    func testHardWorkHasToGoOnForAWhile() {
        var feelings = MacFeelings()
        func take(_ processor: Double, _ seconds: TimeInterval) -> [MacFeelings.Event] { feelings.take(MacReading(processor: processor), at: at(seconds)) }
        XCTAssertEqual(take(0.95, 0), [])
        XCTAssertEqual(take(0.95, 120), [])
        XCTAssertEqual(take(0.6, 140), [], "a pause, and it counts from the start")
        XCTAssertEqual(take(0.95, 160), [])
        XCTAssertEqual(take(0.95, 320), [])
        XCTAssertEqual(take(0.95, 340), [.busy])
        XCTAssertEqual(take(0.8, 500), [])
        XCTAssertEqual(take(0.5, 520), [])
        XCTAssertEqual(take(0.5, 580), [.calm])
        XCTAssertFalse(feelings.isBusy)
    }

    func testTheDisk() {
        var feelings = MacFeelings()
        func take(_ free: Int64?, of size: Int64 = 500) -> [MacFeelings.Event] {
            feelings.take(MacReading(diskFree: free.map { $0 * 1_000_000_000 }, diskSize: size * 1_000_000_000), at: start)
        }
        XCTAssertEqual(take(nil), [])
        XCTAssertEqual(take(71), [])
        XCTAssertEqual(take(24), [.full])
        XCTAssertEqual(take(28), [])
        XCTAssertEqual(take(31), [.roomAgain])
        XCTAssertEqual(take(15, of: 128), [], "a tenth of a small disk is less")
        XCTAssertEqual(take(12, of: 128), [.full])
    }

    @MainActor
    func testItIsNotSaidOverAndOver() {
        let speech = PetSpeech(), reading = MacReading(battery: 0.1, diskFree: 12_000_000_000)
        XCTAssertNotNil(speech.feels(.busy, reading, at: at(0)))
        XCTAssertNil(speech.feels(.busy, reading, at: at(3600)))
        XCTAssertNotNil(speech.feels(.busy, reading, at: at(4 * 3600)))
        XCTAssertEqual(speech.feels(.full, reading, at: at(0)), "好撑……磁盘只剩 12 GB 了")
        XCTAssertNil(speech.feels(.full, reading, at: at(5 * 3600)))
        XCTAssertNotNil(speech.feels(.veryLow, reading, at: at(0)))
        XCTAssertNotNil(speech.feels(.veryLow, reading, at: at(600)), "running out of power is always worth a word")
    }

    @MainActor
    func testTheMacsStateShowsOnThemAndGoesAgain() throws {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.soundEnabled = false
        preferences.keepsHours = false
        preferences.roamingEnabled = false
        let roster = SlimeRoster(preferences: preferences, defaults: MemoryDefaults(), stomachs: nil)
        let delegate = AppDelegate(settingsViewModel: SettingsViewModel(), roster: roster, keepsakes: Keepsakes())
        let slime = try XCTUnwrap(delegate.addSlime()), pet = try XCTUnwrap(slime.pet)
        addTeardownBlock { @MainActor in delegate.removeSlime(slime) }
        let body = pet.bodyFrame

        delegate.felt(MacReading(battery: 0.15, isPluggedIn: false, diskFree: 5_000_000_000, diskSize: 500_000_000_000))
        XCTAssertEqual(pet.restingState, .bored, "drooping")
        XCTAssertTrue(pet.scene.isStuffed)
        XCTAssertEqual(pet.bodyFrame.width, body.width * 1.17, accuracy: 1)
        XCTAssertEqual(pet.bodyFrame.minY, body.minY, accuracy: 1.5, "with its feet where they were")

        let another = try XCTUnwrap(delegate.addSlime())
        addTeardownBlock { @MainActor in delegate.removeSlime(another) }
        XCTAssertEqual(another.pet?.scene.isStuffed, true, "so does one that comes along later")

        delegate.felt(MacReading(battery: 0.15, isPluggedIn: true, diskFree: 90_000_000_000, diskSize: 500_000_000_000))
        XCTAssertEqual(pet.restingState, .idle)
        XCTAssertFalse(pet.scene.isStuffed)
        XCTAssertEqual(pet.bodyFrame.width, body.width, accuracy: 1)
        XCTAssertFalse(pet.scene.sweats)
    }

    /// The real thing: that it can be asked at all, and says something sensible.
    @MainActor
    func testItLooksAtThisMac() async throws {
        var last: MacReading?
        let sense = MacSense { last = $0 }
        sense.start()
        for _ in 0..<100 where last?.diskFree == nil { try await Task.sleep(for: .milliseconds(50)) }
        sense.stop()
        let reading = try XCTUnwrap(last)
        XCTAssertGreaterThan(try XCTUnwrap(reading.diskSize), try XCTUnwrap(reading.diskFree))
        if let battery = reading.battery { XCTAssertTrue((0...1).contains(battery)) }
    }
}
