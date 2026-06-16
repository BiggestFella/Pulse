import XCTest
@testable import Pulse

@MainActor
final class ActiveWorkoutRealAdaptersTests: XCTestCase {
    // BAK-42 — CatalogSwapAlternatives bridges the real ExerciseRepository to the
    // flow's SwapAlternativesProviding: same-muscle-group exercises.
    func testSwapAdapterReturnsSameMuscleGroupExercises() async throws {
        let store = MockStore(seeded: true)
        let mg = try XCTUnwrap(store.exercises.first?.muscleGroup)
        let adapter = CatalogSwapAlternatives(exercises: InMemoryExerciseRepository(store: store))
        let alts = try await adapter.alternatives(muscleGroup: mg)
        XCTAssertFalse(alts.isEmpty)
        XCTAssertTrue(alts.allSatisfy { $0.muscleGroup == mg })
    }

    // BAK-42 — SessionHistory bridges the real SessionRepository to the flow's
    // HistoryRepository: the exercise's logged sets, newest session first, with
    // other exercises' sets filtered out.
    func testHistoryAdapterFlattensRecentSetsNewestFirstAndFiltersExercise() async throws {
        let store = MockStore(seeded: false)
        let exID = UUID()
        let otherID = UUID()
        let cal = SampleData.calendar
        let d1 = cal.date(from: DateComponents(year: 2026, month: 6, day: 10))!
        let d2 = cal.date(from: DateComponents(year: 2026, month: 6, day: 14))!   // newer
        let older = WorkoutSession(
            workoutID: UUID(), startedAt: d1, endedAt: d1,
            sets: [SessionSet(exerciseID: exID, order: 0, reps: 10, weight: 50, type: .working)])
        let newer = WorkoutSession(
            workoutID: UUID(), startedAt: d2, endedAt: d2,
            sets: [SessionSet(exerciseID: otherID, order: 0, reps: 5, weight: 99, type: .working),
                   SessionSet(exerciseID: exID, order: 1, reps: 8, weight: 60, type: .working)])
        store.sessions = [older, newer]

        let adapter = SessionHistory(sessions: InMemorySessionRepository(store: store))
        let sets = try await adapter.recentSets(exerciseID: exID)

        XCTAssertEqual(sets.map(\.weight), [60, 50])            // newest session first
        XCTAssertTrue(sets.allSatisfy { $0.exerciseID == exID }) // other exercise's set excluded
    }

    func testHistoryAdapterEmptyWhenNoSessions() async throws {
        let store = MockStore(seeded: false)
        let adapter = SessionHistory(sessions: InMemorySessionRepository(store: store))
        let sets = try await adapter.recentSets(exerciseID: UUID())
        XCTAssertTrue(sets.isEmpty)
    }
}
