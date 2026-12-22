import SwiftUI
import XCTest
@testable import DesktopPet

final class SettingsViewModelTests: XCTestCase {
    @MainActor
    func testCareButtonsReachTheApp() {
        let viewModel = SettingsViewModel(preferences: PetPreferences(defaults: MemoryDefaults()))
        var received: [CareAction] = []
        viewModel.onCare = { received.append($0) }

        viewModel.care(.feed)
        viewModel.care(.groom)

        XCTAssertEqual(received, [.feed, .groom])
    }

    @MainActor
    func testCharacterPickerShowsTheActivePetAndForwardsPicks() {
        let viewModel = SettingsViewModel(preferences: PetPreferences(defaults: MemoryDefaults()))
        var picked: [String] = []
        viewModel.onSelectCharacter = { picked.append($0.id) }

        viewModel.reloadCharacters()

        XCTAssertEqual(viewModel.selectedCharacterID, CharacterStore.defaultCharacterID)
        XCTAssertTrue(viewModel.characters.contains { $0.id == CharacterStore.defaultCharacterID })

        viewModel.selectCharacter(CharacterStore.defaultCharacterID)
        viewModel.selectCharacter("no-such-character")
        XCTAssertEqual(picked, [CharacterStore.defaultCharacterID], "an unknown id is ignored")
    }

    @MainActor
    func testPersonalityPickerWritesThePreference() {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        let viewModel = SettingsViewModel(preferences: preferences)
        XCTAssertEqual(viewModel.personality, .playful, "shown as the default until the user picks one")

        viewModel.personality = .lazy

        XCTAssertEqual(preferences.personality, .lazy)
    }

    @MainActor
    func testColourPickerWritesAHexColourAndOnlyForPetsThatCanBeRecoloured() {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        let viewModel = SettingsViewModel(preferences: preferences)
        viewModel.reloadCharacters()
        XCTAssertTrue(viewModel.canRecolorBody, "the bundled jelly can be recoloured")

        viewModel.bodyColor = Color(red: 1, green: 138.0 / 255, blue: 0)

        XCTAssertEqual(preferences.bodyColorHex, "#FF8A00")
        XCTAssertEqual(preferences.bodyColor?.hexString, "#FF8A00")
    }

    @MainActor
    func testTheGlassSwitchWritesThePreferenceAndIsOnlyThereWhereItCanWork() {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        let viewModel = SettingsViewModel(preferences: preferences)
        viewModel.reloadCharacters()

        XCTAssertTrue(viewModel.canRefract, "the bundled jelly can be drawn as glass")
        XCTAssertFalse(viewModel.refraction, "off until the user switches it on, as it takes permission")
        viewModel.refraction = true
        XCTAssertTrue(preferences.refractionEnabled)
    }

    @MainActor
    func testEveryCareActionHasAReaction() {
        for action in CareAction.allCases {
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.symbol.isEmpty)
            XCTAssertGreaterThan(action.reaction.duration, 0)
        }
    }

    @MainActor
    func testThePortraitTakesOnTheMoodAndTheColour() throws {
        let jelly = try XCTUnwrap(CharacterStore().characters.first { $0.id == "jelly" })
        let cache = PortraitCache()
        func bytes(_ mood: PetState.Mood, _ colour: NSColor?) throws -> Data {
            try XCTUnwrap(cache.picture(of: jelly, mood: mood, colour: colour)?.dataProvider?.data) as Data
        }
        let happy = try bytes(.happy, nil)
        XCTAssertNotEqual(happy, try bytes(.sleepy, nil))
        XCTAssertNotEqual(happy, try bytes(.happy, NSColor(hex: "#FF94B4")))
        XCTAssertEqual(happy, try bytes(.happy, nil), "and back again")
        XCTAssertLessThan(try XCTUnwrap(cache.picture(of: jelly, mood: .happy, colour: nil)).width, 400, "small")
    }
}
