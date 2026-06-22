import XCTest
@testable import Pulse

@MainActor
final class WorkoutTempoPersistenceTests: XCTestCase {
    private func benchExercise() -> Exercise {
        let v = Variation(name: "Barbell", equipment: "barbell")
        return Exercise(name: "Bench Press", muscleGroup: "Chest",
                        variations: [v], defaultVariationID: v.id)
    }

    func testTempoRoundTripsThroughInMemoryRepo() async throws {
        let store = MockStore(seeded: true)
        let repo = InMemoryWorkoutRepository(store: store)
        var w = Workout(name: "Tempo day", order: 0, exercises: [], targets: [])
        w.exercises = [WorkoutExercise(
            exercise: benchExercise(), variationID: nil, supersetGroup: nil,
            tempo: Tempo(eccentric: 3, pauseBottom: 0, concentric: 1, pauseTop: 0),
            sets: [SetSpec(reps: 5, rir: 2, type: .working)])]
        _ = try await repo.saveWorkout(w)

        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(fetched?.exercises.first?.tempo?.canonical, "3-0-1-0")
    }

    func testLegacyExerciseWithoutTempoReadsBackAsNil() async throws {
        let store = MockStore(seeded: true)
        let repo = InMemoryWorkoutRepository(store: store)
        var w = Workout(name: "Plain", order: 0, exercises: [], targets: [])
        w.exercises = [WorkoutExercise(
            exercise: benchExercise(), variationID: nil, supersetGroup: nil,
            sets: [SetSpec(reps: 10, rir: 2, type: .working)])]   // no tempo
        _ = try await repo.saveWorkout(w)
        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertNil(fetched?.exercises.first?.tempo)
    }
}
