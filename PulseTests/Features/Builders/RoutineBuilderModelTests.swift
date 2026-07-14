import XCTest
@testable import Pulse

@MainActor
final class RoutineBuilderModelTests: XCTestCase {
    private func makeModel(store: MockStore? = nil,
                           days: [BuilderDay]? = BuilderSampleData.defaultRoutineDays) -> RoutineBuilderModel {
        let store = store ?? MockStore()
        return RoutineBuilderModel(
            routines: InMemoryProgramRepository(store: store),
            workouts: InMemoryWorkoutRepository(store: store),
            days: days)
    }

    func testSeededDefaults() {
        let model = makeModel()
        XCTAssertEqual(model.weeks, 8)
        XCTAssertEqual(model.days.count, 5)
        XCTAssertEqual(model.workoutsPerWeek, 4) // 5 days, 1 rest
    }

    // BAK-206: without an explicit seed (and outside `-uiMock`), the builder
    // opens empty — an accidental Save must not persist fictional sample days.
    func testDefaultsToNoDaysOutsideMockPath() {
        let model = makeModel(days: nil)
        XCTAssertTrue(model.days.isEmpty)
        XCTAssertEqual(model.workoutsPerWeek, 0)
    }

    func testIncWeeks() {
        let model = makeModel()
        model.incWeeks()
        XCTAssertEqual(model.weeks, 9)
    }

    func testDecWeeksClampsAtOne() {
        let model = makeModel()
        model.weeks = 1
        model.decWeeks()
        XCTAssertEqual(model.weeks, 1)
    }

    func testAddWorkoutAppendsDay() {
        let model = makeModel()
        let before = model.days.count
        model.addWorkout(BuilderDay(name: "Arms", sub: "4 exercises"))
        XCTAssertEqual(model.days.count, before + 1)
        XCTAssertEqual(model.days.last?.name, "Arms")
    }

    func testAddRestDayAppendsRest() {
        let model = makeModel()
        let beforeWorkouts = model.workoutsPerWeek
        model.addRestDay()
        XCTAssertTrue(model.days.last?.isRest == true)
        XCTAssertEqual(model.workoutsPerWeek, beforeWorkouts) // rest doesn't count
    }

    func testRemoveDay() {
        let model = makeModel()
        let id = model.days[0].id
        model.removeDay(id: id)
        XCTAssertFalse(model.days.contains { $0.id == id })
    }

    func testLoadSavedWorkoutsPopulatesPicker() async {
        let model = makeModel()
        await model.loadSavedWorkouts()
        XCTAssertFalse(model.savedWorkouts.isEmpty)
    }

    func testSaveCallsRepositoryAndSetsSaved() async {
        let store = MockStore()
        let routines = InMemoryProgramRepository(store: store)
        let model = RoutineBuilderModel(
            routines: routines, workouts: InMemoryWorkoutRepository(store: store),
            days: BuilderSampleData.defaultRoutineDays)
        await model.save()
        XCTAssertEqual(model.saveState, .saved)
        let saved = (try? await routines.fetchPrograms())?.first { $0.name == model.name }
        XCTAssertEqual(saved?.weeks, 8)
        // Rest days are excluded from the persisted Program's workouts.
        XCTAssertEqual(saved?.workouts.count, model.workoutsPerWeek)
    }

    // BAK-206: a day picked from the library persists that workout's exercises.
    func testSaveCopiesPickedWorkoutExercises() async {
        let store = MockStore()
        let routines = InMemoryProgramRepository(store: store)
        let model = RoutineBuilderModel(
            routines: routines, workouts: InMemoryWorkoutRepository(store: store),
            days: [])
        await model.loadSavedWorkouts()
        guard let source = model.savedWorkouts.first(where: { !$0.exercises.isEmpty }) else {
            return XCTFail("mock store has no workout with exercises")
        }
        model.addWorkout(BuilderDay(name: source.name, sub: "picked",
                                    sourceWorkoutID: source.id))
        model.addWorkout(BuilderDay(name: "From scratch", sub: "empty"))
        await model.save()
        XCTAssertEqual(model.saveState, .saved)
        let saved = (try? await routines.fetchPrograms())?.first { $0.name == model.name }
        let copied = saved?.workouts.first { $0.name == source.name }
        XCTAssertEqual(copied?.exercises.count, source.exercises.count)
        XCTAssertEqual(copied?.exercises.map(\.exercise.id), source.exercises.map(\.exercise.id))
        XCTAssertEqual(copied?.exercises.map(\.sets.count), source.exercises.map(\.sets.count))
        // Fresh child ids — WorkoutExercise/SetSpec ids are persisted PKs, so the
        // clone must not reuse the library workout's rows.
        let sourceIDs = Set(source.exercises.map(\.id))
        XCTAssertTrue(Set(copied?.exercises.map(\.id) ?? []).isDisjoint(with: sourceIDs))
        // The from-scratch day still saves with no exercises.
        XCTAssertEqual(saved?.workouts.first { $0.name == "From scratch" }?.exercises, [])
    }

    // BAK-235 — the clone keeps each set's planned weight target while still
    // regenerating the SetSpec ids (persisted PKs).
    func testSaveClonedExercisesKeepPlannedWeight() async throws {
        let store = MockStore()
        let routines = InMemoryProgramRepository(store: store)
        let workouts = InMemoryWorkoutRepository(store: store)
        let ex = Exercise(name: "Bench", muscleGroup: "Chest", variations: [])
        let spec = SetSpec(reps: 8, rir: 2, type: .working, weight: 82.5)
        let source = Workout(name: "With Target", order: 0, exercises: [
            WorkoutExercise(exercise: ex, variationID: nil, supersetGroup: nil, sets: [spec]),
        ])
        _ = try await workouts.saveWorkout(source)
        let model = RoutineBuilderModel(routines: routines, workouts: workouts, days: [])
        await model.loadSavedWorkouts()
        model.addWorkout(BuilderDay(name: source.name, sub: "picked",
                                    sourceWorkoutID: source.id))
        await model.save()
        let saved = (try? await routines.fetchPrograms())?.first { $0.name == model.name }
        let copied = saved?.workouts.first { $0.name == source.name }?.exercises.first?.sets.first
        XCTAssertEqual(copied?.weight, 82.5)          // target survives the clone
        XCTAssertNotEqual(copied?.id, spec.id)        // …with a fresh persisted PK
    }

    // BAK-206: orders are contiguous after rest days are dropped.
    func testSaveNumbersWorkoutsContiguouslyAcrossRestDays() async {
        let store = MockStore()
        let routines = InMemoryProgramRepository(store: store)
        let model = RoutineBuilderModel(
            routines: routines, workouts: InMemoryWorkoutRepository(store: store),
            days: [
                BuilderDay(name: "Push", sub: ""),
                BuilderDay(name: "Rest", sub: "Recovery", isRest: true),
                BuilderDay(name: "Pull", sub: ""),
                BuilderDay(name: "Rest", sub: "Recovery", isRest: true),
                BuilderDay(name: "Legs", sub: ""),
            ])
        await model.save()
        let saved = (try? await routines.fetchPrograms())?.first { $0.name == model.name }
        XCTAssertEqual(saved?.workouts.map(\.order), [0, 1, 2])
        XCTAssertEqual(saved?.workouts.map(\.name), ["Push", "Pull", "Legs"])
    }

    func testSaveErrorWhenRepositoryThrows() async {
        let store = MockStore()
        store.forceError = true
        let model = makeModel(store: store)
        await model.save()
        if case .error = model.saveState { } else { XCTFail("expected .error") }
    }
}
