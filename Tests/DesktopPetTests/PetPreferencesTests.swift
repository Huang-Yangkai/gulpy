import XCTest
@testable import DesktopPet

final class PetPreferencesTests: XCTestCase {
    @MainActor
    func testValuesPersistAndComeBack() {
        let defaults = MemoryDefaults()
        let preferences = PetPreferences(defaults: defaults)

        preferences.scale = 1.3
        preferences.activity = 0.5
        preferences.roamRadius = 320
        preferences.needsRate = 2
        preferences.personality = .clingy
        preferences.alwaysOnTop = false
        preferences.soundEnabled = false
        preferences.soundVolume = 0.3
        preferences.roamingEnabled = false
        preferences.launchAtLogin = true
        preferences.refractionEnabled = true
        preferences.showMessages = false
        preferences.keepsHours = false

        let reloaded = PetPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.scale, 1.3)
        XCTAssertEqual(reloaded.activity, 0.5)
        XCTAssertEqual(reloaded.roamRadius, 320)
        XCTAssertEqual(reloaded.needsRate, 2)
        XCTAssertEqual(reloaded.personality, .clingy)
        XCTAssertFalse(reloaded.alwaysOnTop)
        XCTAssertFalse(reloaded.soundEnabled)
        XCTAssertEqual(reloaded.soundVolume, 0.3)
        XCTAssertFalse(reloaded.roamingEnabled)
        XCTAssertTrue(reloaded.launchAtLogin)
        XCTAssertTrue(reloaded.refractionEnabled)
        XCTAssertFalse(reloaded.showMessages)
        XCTAssertFalse(reloaded.keepsHours)
    }

    @MainActor
    func testDefaultsMatchTheOldBehaviour() {
        let preferences = PetPreferences(defaults: MemoryDefaults())

        XCTAssertEqual(preferences.scale, 1)
        XCTAssertEqual(preferences.activity, 1)
        XCTAssertEqual(preferences.roamRadius, 160)
        XCTAssertEqual(preferences.needsRate, 1)
        XCTAssertNil(preferences.personality)
        XCTAssertTrue(preferences.alwaysOnTop)
        XCTAssertTrue(preferences.soundEnabled, "on until the user switches it off")
        XCTAssertEqual(preferences.soundVolume, 0.7)
        XCTAssertTrue(preferences.roamingEnabled)
        XCTAssertFalse(preferences.launchAtLogin)
        XCTAssertFalse(preferences.refractionEnabled, "showing the desktop through the pet waits for the user to ask for it")
        XCTAssertTrue(preferences.showMessages, "what the pet has to say is shown, until the user turns it off")
        XCTAssertTrue(preferences.keepsHours, "it keeps hours unless told not to")
    }

    @MainActor
    func testSizeIsKeptInRange() {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        var changes: [PetPreferences.Key] = []
        preferences.observe { changes.append($0) }

        preferences.setScale(99)
        XCTAssertEqual(preferences.scale, PetPreferences.scaleRange.upperBound)
        preferences.setScale(0.01)
        XCTAssertEqual(preferences.scale, PetPreferences.scaleRange.lowerBound)
        XCTAssertEqual(changes, [.scale, .scale])
    }

    @MainActor
    func testOutOfRangeStoredValuesAreCorrectedWhenLoaded() {
        let defaults = MemoryDefaults()
        defaults.set(99.0, forKey: "desktoppet.pref.scale")
        defaults.set(0.0, forKey: "desktoppet.pref.activity")
        defaults.set(-5.0, forKey: "desktoppet.pref.needsRate")

        let preferences = PetPreferences(defaults: defaults)

        XCTAssertEqual(preferences.scale, PetPreferences.scaleRange.upperBound)
        XCTAssertEqual(preferences.activity, PetPreferences.activityRange.lowerBound)
        XCTAssertEqual(preferences.needsRate, PetPreferences.needsRateRange.lowerBound)
    }

    @MainActor
    func testBodyColourAndOpacityPersist() {
        let defaults = MemoryDefaults()
        let preferences = PetPreferences(defaults: defaults)

        XCTAssertNil(preferences.bodyColorHex, "the artwork's own colour until the user picks one")
        XCTAssertEqual(preferences.opacity, 1)
        XCTAssertEqual(preferences.colourDepth, 0.5)
        preferences.colourDepth = 0.8

        preferences.bodyColorHex = "#FF8A00"
        preferences.setOpacity(0.6)
        let reloaded = PetPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.bodyColor?.hexString, "#FF8A00")
        XCTAssertEqual(reloaded.opacity, 0.6)
        XCTAssertEqual(reloaded.colourDepth, 0.8)

        preferences.bodyColorHex = nil
        XCTAssertNil(PetPreferences(defaults: defaults).bodyColorHex, "choosing the default removes the stored colour")
        preferences.setOpacity(5)
        XCTAssertEqual(preferences.opacity, PetPreferences.opacityRange.upperBound)
        preferences.setOpacity(0)
        XCTAssertEqual(preferences.opacity, PetPreferences.opacityRange.lowerBound)
    }

    @MainActor
    func testHexColoursRoundTrip() {
        for hex in ["#FF8A00", "#7AE0BA", "#000000", "#FFFFFF", "#01FE7F"] {
            XCTAssertEqual(NSColor(hex: hex)!.hexString, hex)
        }
        XCTAssertNil(NSColor(hex: "FF8A00"), "the # is required")
        XCTAssertNil(NSColor(hex: "#FF8A0"), "so are all six digits")
        XCTAssertNil(NSColor(hex: "#GGGGGG"))
    }

    @MainActor
    func testTheOldSoundSwitchCarriesOver() {
        // Before there was more than one sound, the switch was called "clickSound".
        let preferences = PetPreferences(defaults: MemoryDefaults())
        let defaults = MemoryDefaults()
        defaults.set(false, forKey: "desktoppet.pref.clickSound")
        XCTAssertFalse(PetPreferences(defaults: defaults).soundEnabled)

        preferences.setSoundVolume(2)
        XCTAssertEqual(preferences.soundVolume, 1, "volume never goes past full")
        preferences.setSoundVolume(-1)
        XCTAssertEqual(preferences.soundVolume, 0)
    }

    @MainActor
    func testObserversHearOnlyRealChanges() {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        var changes: [PetPreferences.Key] = []
        preferences.observe { changes.append($0) }

        preferences.scale = 1
        XCTAssertEqual(changes, [], "writing the value it already has is not a change")

        preferences.scale = 1.2
        preferences.soundEnabled.toggle()
        XCTAssertEqual(changes, [.scale, .soundEnabled])
    }
}
