import XCTest
@testable import Pulse

@MainActor
final class WorkoutFlexibilityIntegrationTests: XCTestCase {
    func testImplicitDefaultPositionFeedsTheNextVisitAndLeavesOldUnknownSetsUnlabelled() async throws {
        let seated = Variation(name: "Seated"), lying = Variation(name: "Lying")
        let curl = Exercise(name: "Leg Curl", muscleGroup: "Legs", variations: [seated, lying], defaultVariationID: seated.id)
        let workout = Workout(name: "Lower A", order: 0, exercises: [
            WorkoutExercise(exercise: curl, sets: [SetSpec(reps: 10, rir: 2, type: .working)])
        ])
        let store = MockStore(seeded: false)
        let legacySet = SessionSet(exerciseID: curl.id, order: 0, reps: 10, weight: 100, type: .working)
        let yesterday = Date.now.addingTimeInterval(-86400)
        store.sessions = [WorkoutSession(workoutID: workout.id, startedAt: yesterday, endedAt: yesterday, sets: [legacySet])]
        let positions = InMemoryPositionRepository(store: store)
        try await positions.save(pair: PositionPair(first: seated.id, second: lying.id), for: curl.id)
        let sessions = InMemorySessionRepository(store: store)
        let writer = MockSessionWriter()
        writer.onSave = { store.sessions.append($0) }
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                       historyRepo: SessionHistory(sessions: sessions), sessionWriter: writer)
        model.startWorkout(workout)
        model.beginSets()
        await model.awaitSuggestion()
        XCTAssertEqual(model.displayedVariationName(forExercise: 0), "Seated")
        XCTAssertNil(model.targetHistory)
        model.logSet(reps: 10, weight: 20)
        await model.finishAndSave()
        XCTAssertNil(store.sessions.first?.sets.first?.variationID)
        XCTAssertEqual(store.sessions.last?.sets.first?.variationID, seated.id)
        let advice = try await PositionAdvice.forSlot(exercise: curl, planned: seated.id, repository: positions)
        XCTAssertEqual(advice?.next.id, lying.id)
    }

    func testLowerASubstitutionAndEarlyFinishFeedTheNextWorkoutAndMuscleTotals() async throws {
        let seated = Variation(name: "Seated"), lying = Variation(name: "Lying")
        let curl = Exercise(name: "Leg Curl", muscleGroup: "Legs", variations: [seated, lying], defaultVariationID: seated.id)
        let row = WorkoutExercise(exercise: curl, variationID: seated.id,
                                  sets: (0..<3).map { _ in SetSpec(reps: 10, rir: 1, type: .working) })
        let lowerA = Workout(name: "Lower A", order: 0, exercises: [row])
        var bRow = row
        bRow.id = UUID()
        bRow.variationID = lying.id
        let lowerB = Workout(name: "Lower B", order: 1, exercises: [bRow])
        let store = MockStore(seeded: false)
        store.exercises = [curl]
        let usual = Machine(exerciseID: curl.id, name: "Window")
        let backup = Machine(exerciseID: curl.id, name: "Beside rack", loadsKg: [10, 18, 25], convention: .perLeg)
        store.machines = [usual, backup]
        let machines = InMemoryMachineRepository(store: store)
        try await machines.prefer(usual.id, for: curl.id)
        let positions = InMemoryPositionRepository(store: store)
        try await positions.save(pair: PositionPair(first: seated.id, second: lying.id), for: curl.id)
        let sessions = InMemorySessionRepository(store: store)
        let writer = MockSessionWriter()
        writer.onSave = { store.sessions.append($0) }
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(), historyRepo: SessionHistory(sessions: sessions),
                                       sessionWriter: writer, machineRepo: machines)
        let cycle = RollingCycle(workoutIDs: [lowerA.id, lowerB.id], restWeekdays: [], startedAt: Date().addingTimeInterval(-60))
        model.startWorkout(lowerA)
        model.beginSets()
        await model.awaitSuggestion()
        model.swap(exerciseIndex: 0, to: curl, variationID: lying.id)
        await model.awaitSuggestion()
        model.logSet(reps: 10, weight: 45)
        model.afterRest()
        model.selectMachine(backup.id, forExercise: 0)
        await model.awaitSuggestion()
        model.logSet(reps: 9, weight: 18, partials: 2)
        model.finishEarly()
        await model.finishAndSave(countShortenedSession: false)
        let receipt = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(receipt.sets.map(\.machineID), [usual.id, backup.id])
        XCTAssertEqual(receipt.sets.last?.partialReps, 2)
        XCTAssertEqual(receipt.sets.last?.loadConvention, .perLeg)
        XCTAssertEqual(cycle.next(workouts: [lowerA, lowerB], sessions: store.sessions, through: .now), lowerA.id)
        let advice = try await PositionAdvice.forSlot(exercise: curl, planned: lying.id, repository: positions)
        XCTAssertEqual(advice?.next.id, seated.id)
        XCTAssertEqual(advice?.last.workoutName, "Lower A")
        let coverage = CoverageCalculator.summarize(sessions: store.sessions, exercises: [curl], settings: CoverageSettings(), asOf: .now, calendar: .current)
        XCTAssertEqual(coverage[.hamstrings]?.sets, 2)
        model.startWorkout(lowerB)
        model.beginSets()
        await model.awaitSuggestion()
        XCTAssertEqual(model.selectedMachineID(forExercise: 0), usual.id)
    }
}
