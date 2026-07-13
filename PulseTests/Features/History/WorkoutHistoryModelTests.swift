import XCTest
@testable import Pulse

@MainActor
final class WorkoutHistoryModelTests: XCTestCase {
    private func model(_ store: MockStore) -> WorkoutHistoryModel {
        WorkoutHistoryModel(sessionRepo: InMemorySessionRepository(store: store),
                            workoutRepo: InMemoryWorkoutRepository(store: store),
                            programRepo: InMemoryProgramRepository(store: store))
    }

    func testLoadPopulatesSessionsMostRecentFirstAndLoadedPhase() async {
        let m = model(MockStore())
        await m.load()
        XCTAssertEqual(m.phase, .loaded)
        XCTAssertEqual(m.sessions.count, 10)
        // SampleData's freshest session is 1 day ago — first in the list.
        let dates = m.sessions.map(\.date)
        XCTAssertEqual(dates, dates.sorted(by: >))
    }

    func testVolumeLabelIsKilograms() async {
        let m = model(MockStore())
        await m.load()
        XCTAssertTrue(m.sessions.first?.volumeLabel.hasSuffix("KG") ?? false)
    }

    func testDefaultFilterIsAll() {
        let m = model(MockStore())
        XCTAssertEqual(m.selectedFilter, .all)
    }

    func testFilterPRShowsOnlyPRSessions() async {
        let m = model(MockStore())
        await m.load()
        m.select(.pr)
        let shown = m.filteredGroups.flatMap { $0.sessions }
        XCTAssertFalse(shown.isEmpty)
        XCTAssertTrue(shown.allSatisfy(\.hasPR))
    }

    func testFilterProgramAndOneOff() async {
        let m = model(MockStore())
        await m.load()
        // All SampleData sessions belong to the active program.
        m.select(.program)
        XCTAssertTrue(m.filteredGroups.flatMap { $0.sessions }.allSatisfy(\.isProgram))
        m.select(.oneOff)
        XCTAssertTrue(m.filteredGroups.flatMap { $0.sessions }.allSatisfy { !$0.isProgram })
    }

    func testSelectAllRestoresEverything() async {
        let m = model(MockStore())
        await m.load()
        m.select(.pr); m.select(.all)
        XCTAssertEqual(m.filteredGroups.flatMap { $0.sessions }.count, 10)
    }

    func testFilteredGroupsHaveRecencyLabels() async {
        let store = MockStore()
        // Date-independent (BAK-64): anchor `now` to the freshest seeded session so it
        // deterministically lands in THIS WEEK regardless of which weekday the suite runs
        // (a 1-day-ago session is "last week" once today rolls to Monday).
        let freshest = store.sessions.map(\.startedAt).max() ?? Date()
        let m = WorkoutHistoryModel(sessionRepo: InMemorySessionRepository(store: store),
                                    workoutRepo: InMemoryWorkoutRepository(store: store),
                                    programRepo: InMemoryProgramRepository(store: store),
                                    now: freshest)
        await m.load()
        XCTAssertFalse(m.filteredGroups.isEmpty)
        XCTAssertEqual(m.filteredGroups.first?.label, "THIS WEEK")
    }

    func testFilterWithNoMatchesIsEmptyAndProducesNoGroups() async {
        // A store whose only session is a one-off; .pr yields nothing for it.
        let store = MockStore(seeded: false)
        let oneOffWorkout = Workout(name: "Solo", order: 0, exercises: [])
        store.programs = [Program(name: "Inactive", weeks: 1, isActive: false,
                                  workouts: [oneOffWorkout])]
        store.sessions = [WorkoutSession(workoutID: oneOffWorkout.id,
                                         startedAt: Date(), endedAt: Date(), sets: [])]
        let m = model(store)
        await m.load()
        m.select(.pr)
        XCTAssertTrue(m.isEmpty)
        XCTAssertTrue(m.filteredGroups.isEmpty)
    }

    func testEmptyRepoSetsEmptyPhase() async {
        let m = model(MockStore(seeded: false))
        await m.load()
        XCTAssertEqual(m.phase, .empty)
    }

    func testFailingRepoSetsErrorPhaseAndNoStaleData() async {
        let store = MockStore(); store.forceError = true
        let m = model(store)
        await m.load()
        XCTAssertEqual(m.phase, .error)
        XCTAssertTrue(m.sessions.isEmpty)
    }

    func testHeaderCountAndSinceLabel() async {
        let m = model(MockStore())
        await m.load()
        XCTAssertEqual(m.headerCount, 10)
        XCTAssertFalse(m.sinceLabel.isEmpty)
    }

    /// BAK-232: the program chip shows the active program's abbreviated name,
    /// not a hardcoded "PPL".
    func testProgramChipLabelDerivesFromActiveProgram() async {
        // Seeded active program is "Push / Pull / Legs" → "PPL".
        let seeded = model(MockStore())
        await seeded.load()
        XCTAssertEqual(seeded.chipLabel(for: .program), "PPL")

        // A differently-named active program abbreviates from its own name.
        let store = MockStore(seeded: false)
        let w = Workout(name: "A", order: 0, exercises: [])
        store.programs = [Program(name: "Upper Lower", weeks: 4, isActive: true, workouts: [w])]
        store.sessions = [WorkoutSession(workoutID: w.id, startedAt: Date(), endedAt: Date(), sets: [])]
        let m = model(store)
        await m.load()
        XCTAssertEqual(m.chipLabel(for: .program), "UL")
        XCTAssertEqual(m.chipLabel(for: .all), "All")

        // No active program → neutral fallback.
        let bare = model(MockStore(seeded: false))
        await bare.load()
        XCTAssertEqual(bare.chipLabel(for: .program), "Program")
    }
}
