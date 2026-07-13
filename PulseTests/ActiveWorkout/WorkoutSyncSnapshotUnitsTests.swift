import XCTest
@testable import Pulse

/// BAK-239 — the display unit rides along on the phone→watch snapshot and the
/// Live Activity ContentState (weights themselves stay canonical kg). The
/// snapshot field is optional for cross-version Codable back-compat: an older
/// phone build sends no `unit` key and the watch must fall back to kg.
@MainActor
final class WorkoutSyncSnapshotUnitsTests: XCTestCase {

    private func makeModel() -> ActiveWorkoutModel {
        ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                           historyRepo: MockHistoryRepository(),
                           sessionWriter: MockSessionWriter())
    }

    // MARK: - Codable back-compat

    func testLegacyPayloadWithoutUnitDecodesToNilAndReadsAsKg() throws {
        var snapshot = WorkoutSyncSnapshot.idle
        snapshot.unit = .lb
        let data = try JSONEncoder().encode(snapshot)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "unit")   // simulate an older phone build
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(WorkoutSyncSnapshot.self, from: legacy)
        XCTAssertNil(decoded.unit)
        XCTAssertEqual(decoded.unit ?? .kg, .kg)   // the watch's fallback read
    }

    func testUnitRoundTripsThroughCodable() throws {
        var snapshot = WorkoutSyncSnapshot.idle
        snapshot.unit = .lb
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(WorkoutSyncSnapshot.self, from: data)
        XCTAssertEqual(decoded.unit, .lb)
    }

    func testIdleSnapshotDefaultsUnitToNil() {
        XCTAssertNil(WorkoutSyncSnapshot.idle.unit)
    }

    // MARK: - Builders stamp the engine's unit

    func testSyncSnapshotBuilderCarriesModelUnits() {
        let model = makeModel()
        model.units = .lb
        model.startWorkout(ActiveWorkoutSample.workout)
        model.beginSets()
        let snapshot = WorkoutSyncSnapshotBuilder.make(from: model, soundOnRestEnd: true)
        XCTAssertEqual(snapshot.unit, .lb)
    }

    func testLiveActivityContentCarriesModelUnits() {
        let model = makeModel()
        model.units = .lb
        model.startWorkout(ActiveWorkoutSample.workout)
        model.beginSets()
        let state = WorkoutLiveActivityContent.make(from: model, palette: .default)
        XCTAssertEqual(state.unit, .lb)
    }

    func testLiveActivityContentDefaultsToKg() {
        let model = makeModel()
        model.startWorkout(ActiveWorkoutSample.workout)
        model.beginSets()
        let state = WorkoutLiveActivityContent.make(from: model, palette: .default)
        XCTAssertEqual(state.unit, .kg)
    }
}
