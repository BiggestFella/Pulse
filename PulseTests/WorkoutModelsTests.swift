import XCTest
@testable import Pulse

final class WorkoutModelsTests: XCTestCase {
    func testSetSpecCodableRoundTrip() throws {
        let original = SetSpec(reps: 10, rir: 2, type: .working)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SetSpec.self, from: data)
        XCTAssertEqual(decoded, original)
    }

    // BAK-235 — the planned weight target round-trips, and a legacy payload
    // written before the field existed decodes to nil (no target).
    func testSetSpecCodableRoundTripWithWeight() throws {
        let original = SetSpec(reps: 8, rir: 2, type: .working, weight: 82.5)
        let decoded = try JSONDecoder().decode(SetSpec.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.weight, 82.5)
    }

    func testSetSpecDecodesLegacyPayloadWithoutWeight() throws {
        let legacy = #"{"id":"11111111-1111-1111-1111-111111111111","reps":10,"rir":2,"type":"working"}"#
        let decoded = try JSONDecoder().decode(SetSpec.self, from: legacy.data(using: .utf8)!)
        XCTAssertNil(decoded.weight)
        XCTAssertEqual(decoded.reps, 10)
    }

    func testSetTypeHasAllFiveCases() {
        XCTAssertEqual(Set(SetType.allCases),
                       [.working, .warmup, .dropset, .failure, .amrap])
    }

    func testSessionSetCodableRoundTripWithRIR() throws {
        let original = SessionSet(exerciseID: UUID(), order: 0, reps: 8,
                                  weight: 100, type: .working, rir: 1)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SessionSet.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.rir, 1)
    }

    func testSessionSetCodableRoundTripWithoutRIR() throws {
        let original = SessionSet(exerciseID: UUID(), order: 0, reps: 8,
                                  weight: 100, type: .working)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SessionSet.self, from: data)
        XCTAssertNil(decoded.rir)
        XCTAssertEqual(decoded, original)
    }

    private func benchExercise() -> Exercise {
        let v = Variation(name: "Barbell", equipment: "barbell")
        return Exercise(name: "Bench Press", muscleGroup: "Chest",
                        variations: [v], defaultVariationID: v.id)
    }

    func testWorkoutExerciseCodableRoundTripWithTempo() throws {
        let original = WorkoutExercise(
            exercise: benchExercise(), variationID: nil, supersetGroup: nil,
            tempo: Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0),
            sets: [SetSpec(reps: 8, rir: 2, type: .working)])
        let decoded = try JSONDecoder().decode(
            WorkoutExercise.self, from: try JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.tempo?.canonical, "3-1-1-0")
    }

    func testWorkoutExerciseCodableRoundTripWithoutTempo() throws {
        let original = WorkoutExercise(
            exercise: benchExercise(), variationID: nil, supersetGroup: nil,
            sets: [SetSpec(reps: 8, rir: 2, type: .working)])   // no tempo: argument
        let decoded = try JSONDecoder().decode(
            WorkoutExercise.self, from: try JSONEncoder().encode(original))
        XCTAssertNil(decoded.tempo)
        XCTAssertEqual(decoded, original)
    }
}
