import XCTest
@testable import Pulse

/// BAK-239 — the You tab's Units row: `setUnits` persists optimistically
/// through `SettingsRepository`, mirroring the existing toggle behavior.
@MainActor
final class YouModelUnitsTests: XCTestCase {

    func testSetUnitsPersistsAndRoundTrips() async {
        let settingsRepo = InMemorySettingsRepository()
        let model = YouModel(userRepo: InMemoryUserRepository(), settingsRepo: settingsRepo)
        await model.load()

        await model.setUnits(.lb)
        XCTAssertEqual(model.settings.units, .lb)
        XCTAssertNil(model.saveError)

        // A fresh load (same repo instance) sees the persisted value.
        let reloaded = YouModel(userRepo: InMemoryUserRepository(), settingsRepo: settingsRepo)
        await reloaded.load()
        XCTAssertEqual(reloaded.settings.units, .lb)
    }

    func testSetUnitsKeepsValueAndSurfacesErrorOnFailedSave() async {
        let settingsRepo = InMemorySettingsRepository(shouldFailSave: true)
        let model = YouModel(userRepo: InMemoryUserRepository(), settingsRepo: settingsRepo)
        await model.load()

        await model.setUnits(.lb)
        // Optimistic: the new unit stays, the error is non-fatal.
        XCTAssertEqual(model.settings.units, .lb)
        XCTAssertNotNil(model.saveError)
    }

    func testSetUnitsBackToKgPersists() async {
        let settingsRepo = InMemorySettingsRepository(
            initial: UserSettings(units: .lb, defaultRestSeconds: 90,
                                  autoProgressWeight: true, soundOnRestEnd: true))
        let model = YouModel(userRepo: InMemoryUserRepository(), settingsRepo: settingsRepo)
        await model.load()
        XCTAssertEqual(model.settings.units, .lb)

        await model.setUnits(.kg)
        XCTAssertEqual(model.settings.units, .kg)
    }
}
