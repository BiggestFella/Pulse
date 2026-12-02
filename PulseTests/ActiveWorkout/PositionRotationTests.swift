import XCTest
@testable import Pulse

@MainActor
final class PositionRotationTests: XCTestCase {
    let seated = Variation(name: "Seated")
    let lying = Variation(name: "Lying")
    let standing = Variation(name: "Standing")

    func testLatestPerformedPositionAcrossWorkoutsSurvivesMachineSwapAndIgnoresOtherPositions() async throws {
        let exercise = Exercise(name: "Curl", muscleGroup: "Legs", variations: [seated, lying, standing])
        let pair = PositionPair(first: seated.id, second: lying.id)
        let store = MockStore(seeded: false)
        let repo = InMemoryPositionRepository(store: store)
        let date = Date(timeIntervalSince1970: 1000)
        func set(_ variation: Variation, _ order: Int, _ type: SetType = .working) -> SessionSet {
            SessionSet(exerciseID: exercise.id, variationID: variation.id, order: order, reps: 8, weight: 10, type: type, machineID: UUID())
        }
        func session(_ seconds: Int, _ name: String, _ sets: [SessionSet]) -> WorkoutSession {
            let start = date.addingTimeInterval(TimeInterval(seconds))
            return WorkoutSession(workoutID: UUID(), workoutName: name, startedAt: start, endedAt: start, sets: sets)
        }
        store.sessions = [session(10, "Lower A", [set(seated, 0), set(lying, 1)]),
                          session(20, "Other", [set(standing, 0), set(seated, 1, .warmup)])]
        try await repo.save(pair: pair, for: exercise.id)
        let advice = try await PositionAdvice.forSlot(exercise: exercise, planned: lying.id, repository: repo)
        XCTAssertEqual(advice?.next.id, seated.id)
        XCTAssertEqual(advice?.last.workoutName, "Lower A")
        let third = try await PositionAdvice.forSlot(exercise: exercise, planned: standing.id, repository: repo)
        XCTAssertNil(third)
        let last = try await repo.lastPerformance(for: exercise.id, pair: pair)
        XCTAssertEqual(last?.variationId, lying.id)
        XCTAssertEqual(last?.workoutName, "Lower A")
        XCTAssertEqual(last.flatMap { pair.other(than: $0.variationId) }, seated.id)
        store.sessions[0].sets[1].variationID = seated.id
        let corrected = try await repo.lastPerformance(for: exercise.id, pair: pair)
        XCTAssertEqual(corrected?.variationId, seated.id)
        store.sessions[0].endedAt = nil
        let unfinished = try await repo.lastPerformance(for: exercise.id, pair: pair)
        XCTAssertNil(unfinished)
    }

    func testExplicitPairAndLastingSwapPreserveTheOtherWorkoutAndSets() async throws {
        let old = Exercise(name: "Raise", muscleGroup: "Shoulders", variations: [])
        let replacement = Exercise(name: "Curl", muscleGroup: "Legs", variations: [seated, lying, standing])
        let slot = WorkoutExercise(exercise: old, sets: [SetSpec(reps: 12, rir: 2, type: .working, weight: 100)])
        let a = Workout(name: "Lower A", order: 0, exercises: [slot])
        let b = Workout(name: "Lower B", order: 1, exercises: [WorkoutExercise(exercise: old, sets: slot.sets)])
        let store = MockStore(seeded: false)
        store.programs = [Program(name: "Cycle", weeks: 1, workouts: [a,b])]
        let repo = InMemoryPositionRepository(store: store)
        let before = try await repo.pair(for: replacement.id)
        XCTAssertNil(before)
        let pair = PositionPair(first: seated.id, second: lying.id)
        try await repo.save(pair: pair, for: replacement.id)
        XCTAssertNil(pair.other(than: standing.id))
        try await repo.makeUsual(ExerciseSelection(exercise: replacement, variationID: lying.id), slot: slot.id, workout: a.id)
        var cleared = slot.sets
        cleared[0].weight = nil
        XCTAssertEqual(store.allWorkouts[0].exercises[0].sets, cleared)
        store.programs[0].workouts[0].exercises[0].sets[0].weight = 27
        try await repo.makeUsual(ExerciseSelection(exercise: replacement, variationID: lying.id), slot: slot.id, workout: a.id)
        XCTAssertEqual(store.allWorkouts[0].exercises[0].sets[0].weight, 27)
        XCTAssertEqual(store.allWorkouts[0].exercises[0].variationID, lying.id)
        XCTAssertEqual(store.allWorkouts[1], b)
        try await repo.save(pair: nil, for: replacement.id)
        let disabled = try await repo.pair(for: replacement.id)
        XCTAssertNil(disabled)
    }
}
