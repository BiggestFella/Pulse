import XCTest
@testable import Pulse

@MainActor
final class LibraryModelTests: XCTestCase {
    private func makeModel(store: MockStore) -> LibraryModel {
        LibraryModel(folders: InMemoryFolderRepository(store: store),
                     sessionRepo: InMemorySessionRepository(store: store),
                     workoutRepo: InMemoryWorkoutRepository(store: store),
                     exerciseRepo: InMemoryExerciseRepository(store: store),
                     prRepo: InMemoryPRRepository(store: store))
    }

    func testSeededMockStoreSurfacesSampleFolder() async {
        let model = makeModel(store: MockStore(seeded: true))
        await model.load()
        XCTAssertTrue(model.folders.contains { $0.name == "Push Pull Legs" })
    }

    func testLoadSurfacesTopLevelFolders() async {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        _ = try? await repo.createFolder(name: "Cardio", color: .pink, parentID: nil)
        let model = makeModel(store: store)
        await model.load()
        XCTAssertEqual(model.loadState, .loaded)
        XCTAssertEqual(model.folders.map(\.name), ["Cardio"])
    }

    func testRecentWorkoutsJoinSessionWithWorkoutName() async {
        let store = MockStore(seeded: true)            // has a program with named workouts + sessions
        let model = makeModel(store: store)
        await model.load()
        // Each recent row's name resolves from the workout the session referenced.
        let sessions = try! await InMemorySessionRepository(store: store).fetchSessions(limit: 10)
        XCTAssertEqual(model.recentWorkouts.count, min(sessions.count, 10))
        XCTAssertFalse(model.recentWorkouts.contains { $0.name.isEmpty })
    }

    func testEmptyStoreYieldsEmptyFoldersAndRecents() async {
        let store = MockStore(seeded: false)
        let model = makeModel(store: store)
        await model.load()
        XCTAssertTrue(model.folders.isEmpty)
        XCTAssertTrue(model.recentWorkouts.isEmpty)
    }

    func testSelectUpdatesFilter() {
        let model = makeModel(store: MockStore(seeded: false))
        model.select(.exercises)
        XCTAssertEqual(model.selectedFilter, .exercises)
    }

    /// BAK-232: the Workouts/Folders/Programs chips actually filter which
    /// sections render (previously they highlighted but changed nothing).
    func testFilterChipsProjectOnlyMatchingSections() async {
        let model = makeModel(store: MockStore(seeded: true))
        await model.load()
        XCTAssertFalse(model.folders.isEmpty)
        XCTAssertFalse(model.topWorkouts.isEmpty)

        model.select(.folders)
        XCTAssertEqual(model.visibleFolders, model.folders)
        XCTAssertTrue(model.visibleWorkouts.isEmpty)
        XCTAssertTrue(model.visiblePrograms.isEmpty)
        XCTAssertFalse(model.showsRecent)

        model.select(.programs)
        XCTAssertTrue(model.visibleFolders.isEmpty)
        XCTAssertEqual(model.visiblePrograms, model.topPrograms)

        model.select(.workouts)
        XCTAssertTrue(model.visibleFolders.isEmpty)
        XCTAssertTrue(model.visiblePrograms.isEmpty)
        XCTAssertEqual(model.visibleWorkouts, model.topWorkouts)

        model.select(.all)
        XCTAssertEqual(model.visibleFolders, model.folders)
        XCTAssertEqual(model.visibleWorkouts, model.topWorkouts)
        XCTAssertEqual(model.visiblePrograms, model.topPrograms)
        XCTAssertTrue(model.showsRecent)
    }

    func testIsFilteredEmptyWhenChipHasNoContent() async {
        // A world with only a folder: the Workouts chip has nothing to show.
        let store = MockStore(seeded: false)
        _ = try! await InMemoryFolderRepository(store: store)
            .createFolder(name: "Cardio", color: .pink, parentID: nil)
        let model = makeModel(store: store)
        await model.load()
        model.select(.workouts)
        XCTAssertTrue(model.isFilteredEmpty)
        model.select(.folders)
        XCTAssertFalse(model.isFilteredEmpty)
        model.select(.all)
        XCTAssertFalse(model.isFilteredEmpty)
    }

    func testPresentAndDismissCreate() {
        let model = makeModel(store: MockStore(seeded: false))
        model.presentCreate()
        XCTAssertTrue(model.isCreateSheetPresented)
        model.dismissCreate()
        XCTAssertFalse(model.isCreateSheetPresented)
    }

    func testIsAllEmptyTrueOnEmptyStore() async {
        let model = makeModel(store: MockStore(seeded: false))
        await model.load()
        XCTAssertTrue(model.isAllEmpty)
    }

    func testLoadFailureSetsErrorState() async {
        let store = MockStore(seeded: true)
        store.forceError = true
        let model = makeModel(store: store)
        await model.load()
        XCTAssertEqual(model.loadState, .error)
    }

    func testRetryRecoversAfterError() async {
        let store = MockStore(seeded: true)
        store.forceError = true
        let model = makeModel(store: store)
        await model.load()
        XCTAssertEqual(model.loadState, .error)
        store.forceError = false
        await model.retry()
        XCTAssertEqual(model.loadState, .loaded)
    }

    func testRelativeDayBoundaries() {
        let cal = SampleData.calendar
        let now = cal.date(from: DateComponents(year: 2026, month: 6, day: 11, hour: 12))!
        func day(_ d: Int) -> Date { cal.date(byAdding: .day, value: -d, to: now)! }
        XCTAssertEqual(LibraryModel.relativeDay(day(0), now: now, calendar: cal), "Today")
        XCTAssertEqual(LibraryModel.relativeDay(day(1), now: now, calendar: cal), "Yesterday")
        XCTAssertEqual(LibraryModel.relativeDay(day(3), now: now, calendar: cal), "3 days ago")
        XCTAssertEqual(LibraryModel.relativeDay(day(6), now: now, calendar: cal), "6 days ago")
        XCTAssertFalse(LibraryModel.relativeDay(day(7), now: now, calendar: cal).hasSuffix("ago"))
        let old = LibraryModel.relativeDay(day(40), now: now, calendar: cal)
        XCTAssertFalse(old.isEmpty)
        XCTAssertFalse(old.hasSuffix("ago"))
    }

    /// BAK-216 regression: the label must respect the caller's calendar, not a
    /// UTC-pinned one. 9am local today in AEST (UTC+10) is 11pm UTC *yesterday* —
    /// the row must still say "Today".
    func testRelativeDayUsesInjectedCalendarNotUTC() {
        var aest = Calendar(identifier: .gregorian)
        aest.timeZone = TimeZone(identifier: "Australia/Sydney")!
        // 2026-06-11 09:00 AEST == 2026-06-10 23:00 UTC.
        let started = aest.date(from: DateComponents(year: 2026, month: 6, day: 11, hour: 9))!
        let now = aest.date(from: DateComponents(year: 2026, month: 6, day: 11, hour: 10))!
        XCTAssertEqual(LibraryModel.relativeDay(started, now: now, calendar: aest), "Today")
        // Sanity: the old UTC calendar would have said "Yesterday".
        XCTAssertEqual(LibraryModel.relativeDay(started, now: now, calendar: SampleData.calendar),
                       "Yesterday")
    }

    func testRecentSublineHasSetCountAndRelativeDay() {
        let cal = SampleData.calendar
        let now = cal.date(from: DateComponents(year: 2026, month: 6, day: 11, hour: 12))!
        let wid = UUID()
        let workout = Workout(id: wid, name: "Leg day", order: 0, exercises: [])
        let session = WorkoutSession(
            id: UUID(), workoutID: wid,
            startedAt: cal.date(byAdding: .day, value: -1, to: now)!, endedAt: nil,
            sets: [SessionSet(exerciseID: UUID(), order: 0, reps: 5, weight: 100, type: .working)])
        let rows = LibraryModel.recent([session], workouts: [workout], now: now, calendar: cal)
        XCTAssertEqual(rows.first?.name, "Leg day")
        XCTAssertEqual(rows.first?.sub, "1 set · Yesterday")
    }

    func testRequestDeleteEmptyFolderDeletesImmediately() async {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        let folder = try! await repo.createFolder(name: "Empty", color: .blue, parentID: nil)
        let model = makeModel(store: store)
        await model.load()
        await model.requestDelete(LibraryModel.project(folder))
        XCTAssertNil(model.pendingDelete)
        XCTAssertFalse(store.folders.contains { $0.id == folder.id })
    }

    /// BAK-228: a failed folder delete must surface an error, not silently
    /// leave the folder in place as if nothing was asked.
    func testFailedFolderDeleteSurfacesError() async {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        let folder = try! await repo.createFolder(name: "Empty", color: .blue, parentID: nil)
        let model = makeModel(store: store)
        await model.load()
        store.forceError = true
        await model.requestDelete(LibraryModel.project(folder))
        guard case .error = model.saveState else {
            return XCTFail("Expected saveState.error after a failed delete, got \(model.saveState)")
        }
        store.forceError = false
        XCTAssertTrue(store.folders.contains { $0.id == folder.id }, "folder must still exist")
    }

    func testRequestDeleteNonEmptyFolderPromptsWithCount() async {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        let parent = try! await repo.createFolder(name: "Parent", color: .blue, parentID: nil)
        _ = try! await repo.createFolder(name: "Child", color: .teal, parentID: parent.id)
        let model = makeModel(store: store)
        await model.load()
        await model.requestDelete(LibraryModel.project(parent))
        XCTAssertEqual(model.pendingDelete?.itemCount, 1)
        XCTAssertTrue(store.folders.contains { $0.id == parent.id })
        await model.confirmDelete()
        XCTAssertNil(model.pendingDelete)
        XCTAssertFalse(store.folders.contains { $0.id == parent.id })
    }

    /// Spec decision 4 names Library browse by hand: an archived variation
    /// "disappears from pick lists and Library browse". The catalog row counted
    /// the raw embed, so it still read "3 variations" right after the user
    /// archived one of them.
    func testArchivedVariationLeavesTheLibraryVariationCount() async {
        let store = MockStore(seeded: true)
        let multi = store.exercises.first { $0.variations.count > 2 }!
        let model = makeModel(store: store)
        await model.load()
        let row = { model.catalog.flatMap(\.items).first { $0.id == multi.id.uuidString } }
        XCTAssertEqual(row()?.variationCount, multi.variations.count)

        try? await InMemoryExerciseRepository(store: store)
            .archiveVariation(id: multi.variations[0].id)
        await model.load()
        XCTAssertEqual(row()?.variationCount, multi.variations.count - 1)
        // The equipment label reads the same list, so it must not describe the
        // archived variation either.
        XCTAssertEqual(row()?.equipment, multi.variations[1].equipment ?? "")
    }
}
