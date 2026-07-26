import XCTest
@testable import Pulse

/// Returns a fixed PR list (with an exercise id absent from any catalog) to
/// exercise the model's name/muscle placeholder fallback.
private struct StubPRRepository: PRRepository {
    let prs: [PersonalRecord]
    func allPRs() async throws -> [PersonalRecord] { prs }
    func prs(muscleGroup: String) async throws -> [PersonalRecord] { prs }
    func personalBest(forExercise: Exercise.ID) async throws -> PersonalRecord? { prs.first }
    func newPRs(in range: StatRange) async throws -> [PersonalRecord] { [] }
}

@MainActor
final class PersonalRecordsModelTests: XCTestCase {
    private func model(_ store: MockStore) -> PersonalRecordsModel {
        PersonalRecordsModel(prRepo: InMemoryPRRepository(store: store),
                             exerciseRepo: InMemoryExerciseRepository(store: store))
    }

    func testLoadPopulatesRecords() async {
        let m = model(MockStore())
        await m.load()
        XCTAssertEqual(m.phase, .loaded)
        XCTAssertFalse(m.records.isEmpty)
        // names + muscle groups resolved from the catalog (not placeholders)
        XCTAssertFalse(m.records.contains { $0.exerciseName == "Exercise" })
        XCTAssertTrue(m.records.allSatisfy { !$0.muscleGroup.isEmpty })
    }

    func testRecordsSortedByEstimated1RMDescending() async {
        let m = model(MockStore())
        await m.load()
        let oneRMs = m.records.map(\.estimatedOneRepMax)
        XCTAssertEqual(oneRMs, oneRMs.sorted(by: >))
    }

    func testHeroIsHighestAndGridExcludesIt() async {
        let m = model(MockStore())
        await m.load()
        let hero = m.hero
        XCTAssertEqual(hero?.id, m.records.first?.id)
        XCTAssertFalse(m.gridRecords.contains { $0.id == hero?.id })
        XCTAssertEqual(m.gridRecords.count, m.filtered.count - 1)
    }

    func testSelectFiltersByMuscleAndAllClears() async {
        let m = model(MockStore())
        await m.load()
        let muscle = try? XCTUnwrap(m.muscleFilters.first)
        m.select(muscle)
        XCTAssertTrue(m.filtered.allSatisfy { $0.muscleGroup == muscle })
        m.select(nil)
        XCTAssertEqual(m.filtered.count, m.records.count)
    }

    func testFreshThisMonthCountMatchesFreshRecords() async {
        let m = model(MockStore())
        await m.load()
        XCTAssertEqual(m.freshThisMonthCount, m.records.filter(\.isFresh).count)
        XCTAssertEqual(m.trackedCount, m.records.count)
    }

    func testMuscleFiltersAreDistinct() async {
        let m = model(MockStore())
        await m.load()
        XCTAssertEqual(m.muscleFilters.count, Set(m.muscleFilters).count)
    }

    func testEmptyStoreYieldsEmptyPhase() async {
        let m = model(MockStore(seeded: false))
        await m.load()
        XCTAssertEqual(m.phase, .empty)
        XCTAssertNil(m.hero)
    }

    func testUnknownExerciseFallsBackToPlaceholders() async {
        let pr = PersonalRecord(exerciseID: UUID(), variationID: nil, weight: 100, reps: 5,
                                estimatedOneRepMax: 116, achievedAt: Date(), isNew: false)
        let m = PersonalRecordsModel(prRepo: StubPRRepository(prs: [pr]),
                                     exerciseRepo: InMemoryExerciseRepository(store: MockStore(seeded: false)))
        await m.load()
        XCTAssertEqual(m.records.first?.exerciseName, "Exercise")
        XCTAssertEqual(m.records.first?.muscleGroup, "Other")
    }

    /// Spec decision 4 again: a PR is derived from logged sets, so archiving the
    /// exercise must not touch it. Resolving from `fetchCatalog()` kept the
    /// numbers but replaced the identity — name "Exercise", muscle group "Other",
    /// which also silently moved the PR into a different muscle-filter bucket.
    func testArchivedExerciseKeepsItsNameAndMuscleGroupOnItsPR() async {
        let store = MockStore()
        let m = model(store)
        await m.load()
        let target = m.records.first!
        XCTAssertNotEqual(target.exerciseName, "Exercise")

        let archivedID = store.exercises.first { $0.name == target.exerciseName }!.id
        try? await InMemoryExerciseRepository(store: store).archiveExercise(id: archivedID)
        await m.load()

        let after = m.records.first { $0.id == target.id }
        XCTAssertEqual(after?.exerciseName, target.exerciseName)
        XCTAssertEqual(after?.muscleGroup, target.muscleGroup)
        XCTAssertTrue(m.muscleFilters.contains(target.muscleGroup),
                      "the PR must stay in its own muscle-filter bucket")
    }

    func testErrorThenRetryRecovers() async {
        let store = MockStore(); store.forceError = true
        let m = model(store)
        await m.load()
        XCTAssertEqual(m.phase, .error)
        store.forceError = false
        await m.retry()
        XCTAssertEqual(m.phase, .loaded)
    }
}
