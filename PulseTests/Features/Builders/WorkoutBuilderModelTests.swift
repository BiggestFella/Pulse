import XCTest
@testable import Pulse

@MainActor
final class WorkoutBuilderModelTests: XCTestCase {
    // The manipulation tests below need a non-empty builder, so the fixture seeds
    // the sample items explicitly (a real new workout now starts empty — see
    // testNewBuilderStartsEmpty).
    private func makeModel(store: MockStore? = nil) -> WorkoutBuilderModel {
        let store = store ?? MockStore()
        let m = WorkoutBuilderModel(
            workoutID: UUID(),
            catalog: InMemoryExerciseRepository(store: store),
            workouts: InMemoryWorkoutRepository(store: store))
        // Seed the editor directly so the synchronous manipulation tests below have
        // a non-empty, loaded builder without awaiting a repo round-trip.
        m.items = BuilderSampleData.defaultWorkoutItems
        m.loadState = .loaded
        return m
    }

    func testEditorIsEmptyBeforeHydration() {
        let store = MockStore()
        let model = WorkoutBuilderModel(
            workoutID: UUID(),
            catalog: InMemoryExerciseRepository(store: store),
            workouts: InMemoryWorkoutRepository(store: store))
        XCTAssertTrue(model.items.isEmpty)
    }

    func testLoadHydratesNameTargetsAndExercises() async throws {
        let store = MockStore(seeded: true)
        let workouts = InMemoryWorkoutRepository(store: store)
        let w = Workout(name: "Leg Day", weekdays: [2, 4], order: 3,
                        exercises: BuilderSampleData.defaultWorkoutItems.map {
                            WorkoutExercise(exercise: $0.exercise, variationID: $0.variationID,
                                            supersetGroup: $0.supersetGroup, sets: $0.sets) },
                        targets: [.legs])
        _ = try await workouts.saveWorkout(w)
        let m = WorkoutBuilderModel(workoutID: w.id,
                                    catalog: InMemoryExerciseRepository(store: store),
                                    workouts: workouts)
        await m.load()
        XCTAssertEqual(m.loadState, .loaded)
        XCTAssertEqual(m.name, "Leg Day")
        XCTAssertEqual(m.targets, [.legs])
        XCTAssertEqual(m.items.count, BuilderSampleData.defaultWorkoutItems.count)
    }

    func testSavePreservesIDWeekdaysAndOrder() async throws {
        let store = MockStore(seeded: true)
        let workouts = InMemoryWorkoutRepository(store: store)
        let w = Workout(name: "Keep Me", weekdays: [1, 5], order: 7, exercises: [], targets: [])
        _ = try await workouts.saveWorkout(w)
        let m = WorkoutBuilderModel(workoutID: w.id,
                                    catalog: InMemoryExerciseRepository(store: store),
                                    workouts: workouts)
        await m.load()
        m.name = "Renamed"
        await m.save()
        let saved = try await workouts.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.id, w.id)
        XCTAssertEqual(saved?.name, "Renamed")
        XCTAssertEqual(saved?.weekdays, [1, 5])
        XCTAssertEqual(saved?.order, 7)
    }

    func testSeededFixtureHasTwoItems() {
        let model = makeModel()
        XCTAssertEqual(model.items.count, 2)
        XCTAssertEqual(model.items.first?.exercise.name, "Flat bench")
    }

    func testUpdateVariationChangesSelection() {
        let v1 = Variation(name: "Barbell", equipment: "barbell")
        let v2 = Variation(name: "Dumbbell", equipment: "dumbbell")
        let ex = Exercise(name: "Press", muscleGroup: "Chest",
                          variations: [v1, v2], defaultVariationID: v1.id)
        let item = BuilderExercise(exercise: ex, variationID: v1.id,
                                   supersetGroup: nil,
                                   sets: [SetSpec(reps: 8, rir: 2, type: .working)])
        let store = MockStore()
        let model = WorkoutBuilderModel(
            workoutID: UUID(),
            catalog: InMemoryExerciseRepository(store: store),
            workouts: InMemoryWorkoutRepository(store: store))
        model.items = [item]
        model.updateVariation(itemID: item.id, variationID: v2.id)
        XCTAssertEqual(model.items.first?.variationID, v2.id)
    }

    func testTotalSetsSumsSetCounts() {
        let model = makeModel()
        XCTAssertEqual(model.totalSets, 9) // 5 + 4
    }

    func testAddExercisesAppendsAndSkipsDuplicates() async {
        let model = makeModel()
        await model.loadCatalog()
        // Pick a catalog exercise not in the seeded list (seeds are Flat bench /
        // Incline press by name; the SampleData catalog uses different names).
        let newID = model.catalog[1].exercises[0].id
        let before = model.items.count
        model.addExercises([PickedExercise(id: newID, variationID: nil), PickedExercise(id: newID, variationID: nil)]) // duplicate id in the same call
        XCTAssertEqual(model.items.count, before + 1)
        // Adding the same id again is skipped.
        model.addExercises([PickedExercise(id: newID, variationID: nil)])
        XCTAssertEqual(model.items.count, before + 1)
    }

    func testAddedExerciseSeedsADefaultWorkingSet() async {
        let model = makeModel()
        await model.loadCatalog()
        let newID = model.catalog[1].exercises[0].id
        model.addExercises([PickedExercise(id: newID, variationID: nil)])
        XCTAssertEqual(model.items.last?.sets.count, 1)
        XCTAssertEqual(model.items.last?.sets.first?.type, .working)
    }

    func testAddedExerciseSeedsDefaultVariation() async {
        let model = makeModel()
        await model.loadCatalog()
        let picked = model.catalog[0].exercises[0]
        model.addExercises([PickedExercise(id: picked.id, variationID: nil)])
        XCTAssertEqual(model.items.last?.variationID, picked.defaultVariationID)
    }

    func testRemoveItemDropsMatch() {
        let model = makeModel()
        let id = model.items[0].id
        model.removeItem(id: id)
        XCTAssertFalse(model.items.contains { $0.id == id })
        XCTAssertEqual(model.items.count, 1)
    }

    func testToggleLinkAssignsSharedGroupThenUnlinks() {
        let model = makeModel()
        model.toggleLink(at: 0)
        let g0 = model.items[0].supersetGroup
        let g1 = model.items[1].supersetGroup
        XCTAssertNotNil(g0)
        XCTAssertEqual(g0, g1)
        // Toggling again breaks the lower row out.
        model.toggleLink(at: 0)
        XCTAssertNil(model.items[1].supersetGroup)
    }

    func testToggleLinkLastRowIsNoOp() {
        let model = makeModel()
        let last = model.items.count - 1
        model.toggleLink(at: last)
        XCTAssertNil(model.items[last].supersetGroup)
    }

    func testAddSetClonesLastAsWorking() {
        let model = makeModel()
        let id = model.items[0].id
        let before = model.items[0].sets.count
        model.addSet(itemID: id)
        XCTAssertEqual(model.items[0].sets.count, before + 1)
        XCTAssertEqual(model.items[0].sets.last?.type, .working)
    }

    func testRemoveSetRefusesWhenOneRemains() {
        let model = makeModel()
        let id = model.items[1].id
        while model.items.first(where: { $0.id == id })!.sets.count > 1 {
            model.removeSet(itemID: id, index: 0)
        }
        XCTAssertEqual(model.items.first(where: { $0.id == id })!.sets.count, 1)
        model.removeSet(itemID: id, index: 0) // refused
        XCTAssertEqual(model.items.first(where: { $0.id == id })!.sets.count, 1)
    }

    func testUpdateSetClampsRIRToZeroFive() {
        let model = makeModel()
        let id = model.items[0].id
        model.updateSet(itemID: id, index: 0, reps: 9, rir: 99, type: .working)
        XCTAssertEqual(model.items[0].sets[0].rir, 5)
        XCTAssertEqual(model.items[0].sets[0].reps, 9)
        model.updateSet(itemID: id, index: 0, reps: 9, rir: -3, type: .amrap)
        XCTAssertEqual(model.items[0].sets[0].rir, 0)
        XCTAssertEqual(model.items[0].sets[0].type, .amrap)
    }

    func testSaveCallsRepositoryAndSetsSaved() async {
        let store = MockStore()
        let workouts = InMemoryWorkoutRepository(store: store)
        let model = WorkoutBuilderModel(
            workoutID: UUID(),
            catalog: InMemoryExerciseRepository(store: store), workouts: workouts)
        model.name = "Draft WO"
        await model.save()
        XCTAssertEqual(model.saveState, .saved)
        // The draft was persisted into the active program's workouts.
        let saved = try? await workouts.fetchWorkouts()
        XCTAssertTrue(saved?.contains { $0.name == model.name } ?? false)
    }

    func testSaveErrorWhenRepositoryThrows() async {
        let store = MockStore()
        store.forceError = true
        let model = WorkoutBuilderModel(
            workoutID: UUID(),
            catalog: InMemoryExerciseRepository(store: store),
            workouts: InMemoryWorkoutRepository(store: store))
        await model.save()
        if case .error = model.saveState { } else { XCTFail("expected .error") }
    }

    func testMoveReordersItems() {
        let model = makeModel()                 // seeded: [Flat bench, Incline press]
        let firstID = model.items[0].id
        model.move(from: IndexSet(integer: 0), to: 2)   // move row 0 to the end
        XCTAssertEqual(model.items.last?.id, firstID)
        XCTAssertEqual(model.items.count, 2)
    }

    /// `moveItem(from:to:)` takes a *landing* index, not SwiftUI's pre-removal
    /// insertion offset — moving down must not land one row short.
    private func makeThreeItemModel() -> WorkoutBuilderModel {
        let model = makeModel()          // seeded with two items
        var third = model.items[0]
        third.id = UUID()
        model.items.append(third)
        return model
    }

    func testMoveItemDownLandsOnTargetIndex() {
        let model = makeThreeItemModel()
        let ids = model.items.map(\.id)
        model.moveItem(from: 0, to: 2)          // top row to the bottom
        XCTAssertEqual(model.items.map(\.id), [ids[1], ids[2], ids[0]])
    }

    func testMoveItemUpLandsOnTargetIndex() {
        let model = makeThreeItemModel()
        let ids = model.items.map(\.id)
        model.moveItem(from: 2, to: 0)          // bottom row to the top
        XCTAssertEqual(model.items.map(\.id), [ids[2], ids[0], ids[1]])
    }

    func testMoveItemIgnoresNoOpAndOutOfRangeMoves() {
        let model = makeThreeItemModel()
        let ids = model.items.map(\.id)
        model.moveItem(from: 1, to: 1)
        model.moveItem(from: 0, to: 3)
        model.moveItem(from: -1, to: 0)
        XCTAssertEqual(model.items.map(\.id), ids)
    }

    func testAddExercisesPreservesPassedOrder() async {
        let model = makeModel()
        await model.loadCatalog()
        // Three distinct catalog ids in a deliberate order.
        let a = model.catalog[0].exercises[0].id
        let b = model.catalog[1].exercises[0].id
        let c = model.catalog[1].exercises[1].id
        let before = model.items.count
        model.addExercises([PickedExercise(id: c, variationID: nil), PickedExercise(id: a, variationID: nil), PickedExercise(id: b, variationID: nil)])
        let addedIDs = Array(model.items.suffix(model.items.count - before)).map { $0.exercise.id }
        XCTAssertEqual(addedIDs, [c, a, b])  // exact insertion order preserved
    }

    /// A just-created exercise is applied by value: `loadCatalog()` swallows a
    /// failure into `catalogError` and leaves `catalog` untouched, so resolving
    /// through the catalog would silently drop it.
    func testAddExerciseByValueWorksWithAnEmptyCatalog() {
        let model = makeModel()
        XCTAssertTrue(model.catalog.isEmpty)
        let created = Exercise(name: "Belt Squat Machine", muscleGroup: "Legs",
                               variations: [], isCustom: true)
        let before = model.items.count

        model.addExercise(created)

        XCTAssertEqual(model.items.count, before + 1)
        XCTAssertEqual(model.items.last?.exercise.id, created.id)
        XCTAssertEqual(model.items.last?.sets.count, 1)   // same seeding as addExercises
    }

    func testAddExerciseByValueSkipsOneAlreadyInTheWorkout() {
        let model = makeModel()                     // seeded: defaultWorkoutItems
        let existing = model.items[0].exercise
        let before = model.items.count
        model.addExercise(existing)
        XCTAssertEqual(model.items.count, before)
    }

    func testAddExerciseByValueAppliesTheGivenVariation() {
        let model = makeModel()
        let ex = SampleData.exercises.first { $0.variations.count > 1 }!
        let chosen = ex.variations[1].id
        model.addExercise(ex, variationID: chosen)
        XCTAssertEqual(model.items.last?.variationID, chosen)
    }

    func testReplaceExerciseByValueWorksWithAnEmptyCatalog() {
        let model = makeModel()                     // seeded: defaultWorkoutItems
        XCTAssertTrue(model.catalog.isEmpty)
        let itemID = model.items[0].id
        let originalSets = model.items[0].sets
        let created = Exercise(name: "Trap Bar Deadlift", muscleGroup: "Legs",
                               variations: [], isCustom: true)

        model.replaceExercise(itemID: itemID, with: created)

        XCTAssertEqual(model.items[0].exercise.id, created.id)
        XCTAssertEqual(model.items[0].sets, originalSets)   // sets preserved
    }

    func testReplaceExerciseSwapsExerciseAndVariationButKeepsSets() {
        let model = makeModel()                     // seeded: defaultWorkoutItems
        model.catalog = WorkoutBuilderModel.group(SampleData.exercises)  // resolve replacement
        let itemID = model.items[0].id
        let originalSets = model.items[0].sets
        let originalGroup = model.items[0].supersetGroup
        let replacement = SampleData.exercises.first { $0.id != model.items[0].exercise.id }!

        model.replaceExercise(itemID: itemID,
                              with: PickedExercise(id: replacement.id,
                                                   variationID: replacement.defaultVariationID))

        XCTAssertEqual(model.items[0].exercise.id, replacement.id)
        XCTAssertEqual(model.items[0].variationID, replacement.defaultVariationID)
        XCTAssertEqual(model.items[0].sets, originalSets)             // sets preserved
        XCTAssertEqual(model.items[0].supersetGroup, originalGroup)   // grouping preserved
    }

    func testToggleTargetAddsAndRemoves() {
        let model = makeModel()
        model.toggleTarget(.chest)
        model.toggleTarget(.triceps)
        XCTAssertEqual(model.targets, [.chest, .triceps])
        model.toggleTarget(.chest)
        XCTAssertEqual(model.targets, [.triceps])
    }

    func testMakeDraftIncludesTargetsInCanonicalOrder() {
        let model = makeModel()
        model.toggleTarget(.triceps)
        model.toggleTarget(.chest)            // toggled out of order
        XCTAssertEqual(model.makeDraft().targets, [.chest, .triceps]) // canonical allCases order
    }

    func testAddExercisesAppliesChosenVariation() {
        let model = makeModel(); model.catalog = WorkoutBuilderModel.group(SampleData.exercises)
        let ex = SampleData.exercises.first { $0.variations.count > 1 }!
        let chosen = ex.variations[1].id
        model.addExercises([PickedExercise(id: ex.id, variationID: chosen)])
        let added = model.items.first { $0.exercise.id == ex.id }
        XCTAssertEqual(added?.variationID, chosen)
    }

    func testAddExercisesFallsBackToDefaultVariation() {
        let model = makeModel(); model.catalog = WorkoutBuilderModel.group(SampleData.exercises)
        let ex = SampleData.exercises.first { $0.defaultVariationID != nil }!
        model.addExercises([PickedExercise(id: ex.id, variationID: nil)])
        let added = model.items.first { $0.exercise.id == ex.id }
        XCTAssertEqual(added?.variationID, ex.defaultVariationID)
    }

    // BAK-63 — an editor save must not wipe the per-workout settings it doesn't edit.
    func testSavePreservesRestSecondsAndNotes() async throws {
        let store = MockStore(seeded: true)
        let workouts = InMemoryWorkoutRepository(store: store)
        var w = Workout(name: "Keep Settings", weekdays: [1], order: 0, exercises: [], targets: [])
        w.restSeconds = 120
        w.notes = "belt on"
        _ = try await workouts.saveWorkout(w)
        let m = WorkoutBuilderModel(workoutID: w.id,
                                    catalog: InMemoryExerciseRepository(store: store),
                                    workouts: workouts)
        await m.load()
        m.name = "Renamed"
        await m.save()
        let saved = try await workouts.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.restSeconds, 120)     // preserved across the editor's in-place save
        XCTAssertEqual(saved?.notes, "belt on")
        XCTAssertEqual(saved?.name, "Renamed")
    }

    // BAK-69 — per-exercise tempo capture + draft round-trip.
    func testUpdateTempoSetsAndClears() {
        let model = makeModel()
        let id = model.items[0].id
        model.updateTempo(itemID: id,
                          tempo: Tempo(eccentric: 2, pauseBottom: 0, concentric: 2, pauseTop: 0))
        XCTAssertEqual(model.items[0].tempo?.canonical, "2-0-2-0")
        model.updateTempo(itemID: id, tempo: nil)
        XCTAssertNil(model.items[0].tempo)
    }

    func testMakeDraftCarriesTempo() {
        let model = makeModel()
        model.updateTempo(itemID: model.items[0].id,
                          tempo: Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0))
        XCTAssertEqual(model.makeDraft().exercises.first?.tempo?.canonical, "3-1-1-0")
    }

    // MARK: BAK-235 — planned weight targets

    func testUpdateSetWeightStoresKilogramsAndZeroClearsToNil() {
        let model = makeModel()
        let id = model.items[0].id
        model.updateSetWeight(itemID: id, index: 0, weight: 82.5)
        XCTAssertEqual(model.items[0].sets[0].weight, 82.5)
        model.updateSetWeight(itemID: id, index: 0, weight: 0)    // zero = no target
        XCTAssertNil(model.items[0].sets[0].weight)
        model.updateSetWeight(itemID: id, index: 0, weight: -5)   // negative never stored
        XCTAssertNil(model.items[0].sets[0].weight)
        model.updateSetWeight(itemID: id, index: 0, weight: 60)
        model.updateSetWeight(itemID: id, index: 0, weight: nil)  // empty entry clears
        XCTAssertNil(model.items[0].sets[0].weight)
    }

    func testAddSetClonesLastSetsWeight() {
        let model = makeModel()
        let id = model.items[0].id
        let lastIndex = model.items[0].sets.count - 1
        model.updateSetWeight(itemID: id, index: lastIndex, weight: 45)
        model.addSet(itemID: id)
        XCTAssertEqual(model.items[0].sets.last?.weight, 45)
    }

    // Builder round-trip: a planned weight survives load → edit → save.
    func testWeightSurvivesLoadAndSaveRoundTrip() async throws {
        let store = MockStore(seeded: true)
        let workouts = InMemoryWorkoutRepository(store: store)
        var item = BuilderSampleData.defaultWorkoutItems[0]
        item.sets[1].weight = 77.5
        let w = Workout(name: "Targets", weekdays: [], order: 0,
                        exercises: [WorkoutExercise(exercise: item.exercise,
                                                    variationID: item.variationID,
                                                    supersetGroup: nil, sets: item.sets)])
        _ = try await workouts.saveWorkout(w)
        let m = WorkoutBuilderModel(workoutID: w.id,
                                    catalog: InMemoryExerciseRepository(store: store),
                                    workouts: workouts)
        await m.load()
        XCTAssertEqual(m.items[0].sets[1].weight, 77.5)           // hydrated into the editor
        m.updateSetWeight(itemID: m.items[0].id, index: 0, weight: 40)
        await m.save()
        let saved = try await workouts.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.exercises[0].sets[0].weight, 40)    // new target persisted
        XCTAssertEqual(saved?.exercises[0].sets[1].weight, 77.5)  // existing target kept
    }

    // The sheet's input filter: digits plus one decimal separator ("," → "."),
    // capped at 6 characters.
    func testSanitizedWeightInputFiltersToOneDecimalNumber() {
        XCTAssertEqual(SetEditorSheet.sanitizedWeightInput("82.5"), "82.5")
        XCTAssertEqual(SetEditorSheet.sanitizedWeightInput("62,5"), "62.5")
        XCTAssertEqual(SetEditorSheet.sanitizedWeightInput("1.2.3"), "1.23")
        XCTAssertEqual(SetEditorSheet.sanitizedWeightInput("abc"), "")
        XCTAssertEqual(SetEditorSheet.sanitizedWeightInput("1234567"), "123456")
    }
}
