import XCTest
@testable import Pulse

@MainActor
final class WorkoutSettingsModelTests: XCTestCase {
    /// Seeds a "Push" workout (Mon, Chest, sample exercises) into the active program.
    private func seedWorkout(_ store: MockStore) async throws -> Workout {
        let repo = InMemoryWorkoutRepository(store: store)
        let w = Workout(name: "Push", weekdays: [1], order: 0,
                        exercises: BuilderSampleData.defaultWorkoutItems.map {
                            WorkoutExercise(exercise: $0.exercise, variationID: $0.variationID,
                                            supersetGroup: $0.supersetGroup, sets: $0.sets) },
                        targets: [.chest])
        _ = try await repo.saveWorkout(w)
        return w
    }

    private func model(_ store: MockStore, _ id: Workout.ID) -> WorkoutSettingsModel {
        WorkoutSettingsModel(workoutID: id,
                             workoutRepo: InMemoryWorkoutRepository(store: store),
                             scheduleRepo: InMemoryScheduleRepository(store: store),
                             folderRepo: InMemoryFolderRepository(store: store))
    }

    func testLoadHydratesAllSettings() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let m = model(store, w.id)
        await m.load()
        XCTAssertEqual(m.loadState, .loaded)
        XCTAssertEqual(m.weekdays, [1])
        XCTAssertEqual(m.targets, [.chest])
        XCTAssertNil(m.restSeconds)
        XCTAssertEqual(m.notes, "")
    }

    func testSettingRestNotesPersistsAndKeepsExercises() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.setRestSeconds(120)
        await m.setNotes("Belt on top sets")
        let saved = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.restSeconds, 120)
        XCTAssertEqual(saved?.notes, "Belt on top sets")
        XCTAssertEqual(saved?.exercises.count, BuilderSampleData.defaultWorkoutItems.count)  // exercises preserved
        XCTAssertEqual(saved?.weekdays, [1])                                                 // schedule preserved
    }

    func testToggleWeekdayAndTargetPersist() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.toggleWeekday(5)         // add Friday
        await m.toggleTarget(.back)
        let saved = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.weekdays, [1, 5])
        XCTAssertEqual(Set(saved?.targets ?? []), [.chest, .back])
    }

    func testUseDefaultRestClearsOverride() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.setRestSeconds(120)
        await m.useDefaultRest()
        let saved = try await repo.fetchWorkout(id: w.id)
        XCTAssertNil(saved?.restSeconds)
    }

    func testRestClampsToBounds() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.setRestSeconds(5)          // below 15 → clamps to 15
        let low = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(low?.restSeconds, 15)
        await m.setRestSeconds(9999)       // above 600 → clamps to 600
        let high = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(high?.restSeconds, 600)
    }

    func testDeleteRemovesWorkout() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.delete()
        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertNil(fetched)
        XCTAssertTrue(m.deleted)
    }

    func testScheduleOnDateWritesPlanEntry() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let schedule = InMemoryScheduleRepository(store: store)
        let m = WorkoutSettingsModel(workoutID: w.id,
                                     workoutRepo: InMemoryWorkoutRepository(store: store),
                                     scheduleRepo: schedule,
                                     folderRepo: InMemoryFolderRepository(store: store))
        await m.load()
        let date = SampleData.calendar.date(from: DateComponents(year: 2026, month: 6, day: 16))!
        await m.scheduleOnDate(date)
        let entry = try await schedule.plan(for: date)
        XCTAssertEqual(entry, .workout(w.id))
    }

    // MARK: - Failed writes surface instead of being swallowed (BAK-228)

    func testFailedPersistSurfacesErrorState() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let m = model(store, w.id)
        await m.load()
        store.forceError = true
        await m.setRestSeconds(120)
        guard case .error = m.saveState else {
            return XCTFail("Expected saveState.error after a failed persist, got \(m.saveState)")
        }
        // Recovery: the next successful write clears the error.
        store.forceError = false
        await m.setRestSeconds(120)
        XCTAssertEqual(m.saveState, .saved)
    }

    func testFailedDeleteDoesNotMarkDeletedAndSurfacesError() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        store.forceError = true
        await m.delete()
        XCTAssertFalse(m.deleted, "a failed delete must not read as success")
        guard case .error = m.saveState else {
            return XCTFail("Expected saveState.error after a failed delete, got \(m.saveState)")
        }
        store.forceError = false
        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertNotNil(fetched, "workout must still exist after the failed delete")
    }

    func testFailedMoveRevertsFolderSelection() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let folders = InMemoryFolderRepository(store: store)
        let folder = try await folders.createFolder(name: "Push days", color: .default, parentID: nil)
        let m = model(store, w.id)
        await m.load()
        XCTAssertNil(m.folderID)
        store.forceError = true
        await m.setFolder(folder.id)
        XCTAssertNil(m.folderID, "UI must not claim a move that didn't happen")
        guard case .error = m.saveState else {
            return XCTFail("Expected saveState.error after a failed move, got \(m.saveState)")
        }
    }

    func testLoadHydratesCurrentFolder() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let folders = InMemoryFolderRepository(store: store)
        let folder = try await folders.createFolder(name: "Push days", color: .default, parentID: nil)
        try await folders.moveWorkout(id: w.id, toFolder: folder.id)
        let m = WorkoutSettingsModel(workoutID: w.id,
                                     workoutRepo: InMemoryWorkoutRepository(store: store),
                                     scheduleRepo: InMemoryScheduleRepository(store: store),
                                     folderRepo: folders)
        await m.load()
        XCTAssertEqual(m.folderID, folder.id)
    }
}
