import XCTest
@testable import Pulse

@MainActor
final class ActiveWorkoutRealAdaptersTests: XCTestCase {
    // CatalogSwapAlternatives bridges the real ExerciseRepository to the flow's
    // SwapCatalogProviding: the full catalog feeds the swap picker, which filters
    // and searches it client-side.
    func testSwapAdapterReturnsFullCatalog() async throws {
        let store = MockStore(seeded: true)
        let repo = InMemoryExerciseRepository(store: store)
        let adapter = CatalogSwapAlternatives(exercises: repo)
        let all = try await adapter.catalog()
        let expected = try await repo.fetchCatalog()
        XCTAssertFalse(all.isEmpty)
        XCTAssertEqual(Set(all.map(\.id)), Set(expected.map(\.id)))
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

    // BAK-310 — the grouped view keeps each session's identity and date (newest
    // first), filters other exercises' sets, and drops sessions the filter
    // empties, so the History sheet can date rows and tint them per session.
    func testHistoryAdapterGroupsKeepSessionIdentityAndDropEmptiedSessions() async throws {
        let store = MockStore(seeded: false)
        let exID = UUID()
        let otherID = UUID()
        let cal = SampleData.calendar
        let d1 = cal.date(from: DateComponents(year: 2026, month: 6, day: 10))!
        let d2 = cal.date(from: DateComponents(year: 2026, month: 6, day: 14))!   // newer
        let d3 = cal.date(from: DateComponents(year: 2026, month: 6, day: 12))!
        let older = WorkoutSession(
            workoutID: UUID(), startedAt: d1, endedAt: d1,
            sets: [SessionSet(exerciseID: exID, order: 0, reps: 10, weight: 50, type: .working),
                   SessionSet(exerciseID: exID, order: 1, reps: 8, weight: 52.5, type: .working)])
        let newer = WorkoutSession(
            workoutID: UUID(), startedAt: d2, endedAt: d2,
            sets: [SessionSet(exerciseID: otherID, order: 0, reps: 5, weight: 99, type: .working),
                   SessionSet(exerciseID: exID, order: 1, reps: 8, weight: 60, type: .working)])
        let unrelated = WorkoutSession(
            workoutID: UUID(), startedAt: d3, endedAt: d3,
            sets: [SessionSet(exerciseID: otherID, order: 0, reps: 5, weight: 90, type: .working)])
        store.sessions = [older, newer, unrelated]

        let adapter = SessionHistory(sessions: InMemorySessionRepository(store: store))
        let groups = try await adapter.recentSetGroups(exerciseID: exID)

        XCTAssertEqual(groups.map(\.id), [newer.id, older.id])       // newest session first
        XCTAssertEqual(groups.map(\.date), [d2, d1])                 // session dates survive
        XCTAssertEqual(groups.map { $0.sets.map(\.weight) }, [[60], [50, 52.5]])
        // The flat view is exactly the groups flattened — the pre-BAK-310 contract.
        let flat = try await adapter.recentSets(exerciseID: exID)
        XCTAssertEqual(flat, groups.flatMap(\.sets))
    }
}
