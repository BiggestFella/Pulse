import XCTest
@testable import Pulse

@MainActor
final class MachineSetupTests: XCTestCase {
    func testOfflineCachesNeverCrossAccountsOrHideServerRejections() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner = UUID()
        var account = owner
        let cache = WorkoutSetupCache(storage: OfflineReadCache(directory: directory), account: { account })
        let read: () async throws -> [Int] = { throw URLError(.notConnectedToInternet) }
        _ = try await cache.read("machines.test") { [1, 2] }
        let cached = try await cache.read("machines.test", fetch: read)
        XCTAssertEqual(cached, [1, 2])
        account = UUID()
        do { _ = try await cache.read("machines.test", fetch: read); XCTFail("Read another account’s cache") }
        catch { XCTAssertTrue(SaveClassification.isOffline(error)) }
        account = owner
        do {
            let _: [Int] = try await cache.read("machines.test") { throw RepositoryError.forced }
            XCTFail("Served cached data after rejection")
        } catch { XCTAssertEqual(error as? RepositoryError, .forced) }
    }

    func testArchivedOnlyMachinesAllowAnUntaggedPlannedBaseline() async {
        let exercise = ActiveWorkoutSample.bench
        let store = MockStore(seeded: false)
        var archived = Machine(exerciseID: exercise.id, name: "Removed bench")
        archived.archivedAt = .now
        store.machines = [archived]
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: SessionHistory(sessions: InMemorySessionRepository(store: store)), sessionWriter: MockSessionWriter(),
            machineRepo: InMemoryMachineRepository(store: store))
        let slot = WorkoutExercise(exercise: exercise, variationID: exercise.variations.first?.id,
                                   sets: [SetSpec(reps: 8, rir: 2, type: .working, weight: 64)])
        model.startWorkout(Workout(name: "Press", order: 0, exercises: [slot]))
        await model.awaitSuggestion()
        XCTAssertNil(model.selectedMachineID(forExercise: 0))
        XCTAssertEqual(model.seedWeight, 64)
    }

    func testColdOfflineMachineLookupCanRetryWithoutBorrowingThePlan() async {
        let store = MockStore(seeded: false)
        let exercise = ActiveWorkoutSample.bench
        let apparatus = Machine(exerciseID: exercise.id, name: "Preferred", convention: .perHand)
        store.machines = [apparatus]
        store.forceError = true
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                       historyRepo: MockHistoryRepository(),
                                       sessionWriter: MockSessionWriter(),
                                       machineRepo: InMemoryMachineRepository(store: store))
        model.startWorkout(Workout(name: "Press", order: 0, exercises: [
            WorkoutExercise(exercise: exercise, variationID: exercise.variations.first?.id,
                            sets: [SetSpec(reps: 8, rir: 2, type: .working, weight: 90)])
        ]))
        await model.awaitSuggestion()
        XCTAssertTrue(model.historyUnavailable)
        XCTAssertEqual(model.seedWeight, 0)
        store.forceError = false
        await model.refreshMachines(forExercise: 0)
        await model.awaitSuggestion()
        XCTAssertEqual(model.selectedMachineID(forExercise: 0), apparatus.id)
        XCTAssertEqual(model.setup(for: 0).convention, .perHand)
        XCTAssertFalse(model.historyUnavailable)
        XCTAssertEqual(model.seedWeight, 0)
    }

    func testUntaggedPerLegConventionSurvivesResumeAndFiltersSameSessionSeeds() async {
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                       historyRepo: EmptyHistoryRepository(),
                                       sessionWriter: MockSessionWriter())
        model.startWorkout(ActiveWorkoutSample.workout)
        model.skipSet()
        model.setConvention(.perLeg, forExercise: 0)
        model.logSet(reps: 10, weight: 31)
        model.afterRest()
        model.restore(from: model.snapshot)
        await model.awaitSuggestion()
        XCTAssertEqual(model.setup(for: 0).convention, .perLeg)
        XCTAssertEqual(model.seedWeight, 31)
        model.setConvention(.total, forExercise: 0)
        XCTAssertEqual(model.seedWeight, 0)
    }

    func testGymSwitchingPreservesThreeSetupsAndPreference() async throws {
        let store = MockStore(seeded: false)
        let machines = InMemoryMachineRepository(store: store)
        let sessions = InMemorySessionRepository(store: store)
        let leg = ActiveWorkoutSample.bench
        let variation = leg.variations[0].id
        let usual = Machine(exerciseID: leg.id, name: "Window")
        let backup = Machine(exerciseID: leg.id, name: "West", notes: "Blue pin",
                             loadsKg: [11, 19, 31], convention: .perLeg)
        store.machines = [usual, backup]
        try await machines.prefer(usual.id, for: leg.id)
        let day = Date(timeIntervalSince1970: 1_000)
        let untagged = SessionSet(exerciseID: leg.id, variationID: variation, order: 1,
                                  reps: 12, weight: 15, type: .working)
        store.sessions = [WorkoutSession(workoutID: nil, startedAt: day, endedAt: day, sets: [
            SessionSet(exerciseID: leg.id, variationID: variation, order: 0,
                       reps: 12, weight: 19, type: .working, machineID: backup.id, loadConvention: .perLeg),
            untagged,
            SessionSet(exerciseID: leg.id, variationID: variation, order: 2,
                       reps: 12, weight: 99, type: .working, machineID: backup.id, loadConvention: .total),
            SessionSet(exerciseID: leg.id, variationID: nil, order: 3,
                       reps: 12, weight: 85, type: .working, machineID: backup.id, loadConvention: .perLeg)
        ])]
        let workout = Workout(name: "Legs", order: 0, exercises: [WorkoutExercise(
            exercise: leg, variationID: variation, sets: Array(repeating:
                SetSpec(reps: 12, rir: 1, type: .working, weight: 90), count: 3))])
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                       historyRepo: SessionHistory(sessions: sessions),
                                       sessionWriter: MockSessionWriter(), machineRepo: machines)
        model.startWorkout(workout)
        model.beginSets()
        await model.awaitSuggestion()
        XCTAssertEqual(model.selectedMachineID(forExercise: 0), usual.id)
        model.logSet(reps: 12, weight: 55)
        model.afterRest()
        model.selectMachine(backup.id, forExercise: 0)
        await model.awaitSuggestion()
        XCTAssertEqual(model.seedWeight, 31)
        XCTAssertEqual(model.targetHistory?.date, day)
        XCTAssertEqual(model.targetHistory?.sets.map(\.weight), [19])
        model.logSet(reps: 10, weight: 31)
        model.afterRest()
        let third = await model.addMachine(named: "Third", forExercise: 0)
        await model.awaitSuggestion()
        XCTAssertNil(model.currentSuggestion)
        XCTAssertEqual(model.seedWeight, 0)
        model.logSet(reps: 12, weight: 9)
        XCTAssertEqual(model.loggedSets[0]?.machineID, usual.id)
        XCTAssertEqual(model.loggedSets[1]?.loadConvention, .perLeg)
        XCTAssertEqual(model.loggedSets[2]?.machineID, third?.id)
        model.startWorkout(workout)
        await model.awaitSuggestion()
        XCTAssertEqual(model.selectedMachineID(forExercise: 0), usual.id)
        try await sessions.tagUntaggedSet(untagged.id, sessionID: store.sessions[0].id,
                                          exerciseID: leg.id, machine: backup)
        XCTAssertEqual(store.sessions[0].sets[1].machineID, backup.id)
        XCTAssertEqual(store.sessions[0].sets[1].loadConvention, backup.convention)
        do {
            try await sessions.tagUntaggedSet(untagged.id, sessionID: store.sessions[0].id, exerciseID: leg.id, machine: usual)
            XCTFail("A competing tag must preserve the first confirmed setup")
        } catch {
            XCTAssertEqual(store.sessions[0].sets[1].loadConvention, backup.convention)
        }
        XCTAssertEqual(store.sessions[0].sets[0].machineID, backup.id)
        try await machines.prefer(backup.id, for: leg.id)
        model.startWorkout(workout)
        await model.awaitSuggestion()
        XCTAssertEqual(model.selectedMachineID(forExercise: 0), backup.id)
    }
}
