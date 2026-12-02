import XCTest
@testable import Pulse

// BAK-311 — machine tagging in the active-workout engine: preferred default
// seeding, explicit "no machine", per-slot stamping on logged sets, swap
// resets, archive fallout, machine-scoped suggestion history, and snapshot
// persistence (including a pre-BAK-311 snapshot decoding cleanly).
@MainActor
final class MachineTaggingTests: XCTestCase {

    // `machines` defaults to nil and is coalesced to a fresh MockMachineRepository
    // in the body: MockMachineRepository is @MainActor, and a default-argument
    // value is evaluated in a nonisolated context, so it can't be constructed
    // there — only here, inside this @MainActor method. No test needs a truly
    // nil machineRepo (supportsMachines == false).
    private func model(history: HistoryRepository = MockHistoryRepository(tagged: true),
                       machines: (any MachineRepository)? = nil)
    -> ActiveWorkoutModel {
        let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                   historyRepo: history,
                                   sessionWriter: MockSessionWriter(),
                                   machineRepo: machines ?? MockMachineRepository())
        m.startWorkout(ActiveWorkoutSample.workout)
        m.beginSets()
        return m
    }

    // The mock marks Machine A as preferred, so the slot
    // seeds to it — the "usual machine, zero taps" case.
    func testDefaultsToPreferredMachine() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)
        XCTAssertEqual(m.selectedMachineID(forExercise: 0), MockMachineRepository.machineAID)
        XCTAssertEqual(m.selectedMachineName(forExercise: 0), "Machine A")
    }

    func testLogSetStampsTheSlotSelection() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)
        m.logSet(reps: 10, weight: 55)
        XCTAssertEqual(m.loggedSets[0]?.machineID, MockMachineRepository.machineAID)
    }

    // An explicit "No machine" must survive later suggestion loads (the
    // default seeding must not resurrect the preferred machine) and stamp nil.
    func testExplicitNoMachineIsNotReseeded() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)
        m.selectMachine(nil, forExercise: 0)
        await m.loadSuggestion(forStepIndex: 0)
        XCTAssertNil(m.selectedMachineID(forExercise: 0))
        m.logSet(reps: 10, weight: 55)
        XCTAssertNil(m.loggedSets[0]?.machineID)
    }

    // With no tagged history, a single active machine is the obvious default.
    func testSeedsOnlyMachineWhenHistoryHasNoTags() async {
        struct OneMachineRepo: MachineRepository {
            let id: Machine.ID
            func machines(forExercise exerciseID: Exercise.ID) async throws -> [Machine] {
                [Machine(id: id, exerciseID: exerciseID, name: "Only one")]
            }
            func saveMachine(_ machine: Machine) async throws -> Machine { machine }
            func prefer(_ id: Machine.ID, for exerciseID: Exercise.ID) async throws {}
            func archiveMachine(id: Machine.ID) async throws {}
        }
        let only = UUID()
        let m = model(history: EmptyHistoryRepository(), machines: OneMachineRepo(id: only))
        await m.loadSuggestion(forStepIndex: 0)
        XCTAssertEqual(m.selectedMachineID(forExercise: 0), only)
    }

    // An explicit preference works even before the first working set.
    func testExplicitPreferenceWinsEvenWithoutTaggedHistory() async {
        let m = model(history: EmptyHistoryRepository())
        await m.loadSuggestion(forStepIndex: 0)
        XCTAssertEqual(m.selectedMachineID(forExercise: 0), MockMachineRepository.machineAID)
    }

    func testSwapClearsTheSlotSelectionAndReseeds() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)
        XCTAssertEqual(m.selectedMachineID(forExercise: 0), MockMachineRepository.machineAID)
        m.selectMachine(MockMachineRepository.machineBID, forExercise: 0)
        m.swap(exerciseIndex: 0,
               to: Exercise(name: "Barbell Bench", muscleGroup: "Chest", variations: []))
        // The swap dropped the manual pick; the reload re-seeds from the
        // swapped-in exercise's own preference.
        await m.awaitSuggestion()
        XCTAssertEqual(m.selectedMachineName(forExercise: 0), "Machine A")
        XCTAssertNotEqual(m.selectedMachineID(forExercise: 0), MockMachineRepository.machineAID)
    }

    func testChangingOnlyTheVariationKeepsThePhysicalMachine() async {
        let m = model()
        await m.awaitSuggestion()
        m.selectMachine(MockMachineRepository.machineBID, forExercise: 0)
        var exercise = m.displayedExercise(forExercise: 0)
        let narrow = Variation(name: "Narrow", equipment: nil)
        exercise.variations.append(narrow)
        m.swap(exerciseIndex: 0, to: exercise, variationID: narrow.id)
        await m.awaitSuggestion()
        XCTAssertEqual(m.selectedMachineID(forExercise: 0), MockMachineRepository.machineBID)
        XCTAssertEqual(m.setup(for: 0).convention, .perHand)
    }

    // Archiving the selected machine drops the slot to an explicit "no
    // machine" — never silently re-tagging with something else.
    func testArchivingSelectedMachineUntagsTheSlot() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)
        await m.archiveMachine(MockMachineRepository.machineAID, forExercise: 0)
        XCTAssertNil(m.selectedMachineID(forExercise: 0))
        await m.loadSuggestion(forStepIndex: 0)   // must not re-seed: choice was explicit
        XCTAssertNil(m.selectedMachineID(forExercise: 0))
        XCTAssertEqual(m.machineOptions(forExercise: 0).map(\.name), ["Machine B"])
        // History rows still resolve the archived machine's name.
        XCTAssertEqual(m.machineName(MockMachineRepository.machineAID, forExercise: 0), "Machine A")
    }

    func testLastSessionSetsNeverBorrowsAnotherSetup() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)   // seeds Machine A
        let exID = ActiveWorkoutSample.bench.id
        func set(order: Int, weight: Double, machine: Machine.ID? = nil) -> SessionSet {
            SessionSet(exerciseID: exID, variationID: ActiveWorkoutSample.bench.variations.first?.id, order: order, reps: 10, weight: weight,
                       type: .working, machineID: machine)
        }
        // Newest session on Machine B, older session on Machine A: a slot
        // tagged Machine A reads its "last time" from the newest session ON
        // MACHINE A — never Machine B's numbers, never a flattened mix.
        let groups = [
            HistoricSetGroup(id: UUID(), date: .now.addingTimeInterval(-86_400),
                             sets: [set(order: 1, weight: 80,
                                        machine: MockMachineRepository.machineBID)]),
            HistoricSetGroup(id: UUID(), date: .now.addingTimeInterval(-3 * 86_400),
                             sets: [set(order: 2, weight: 50,
                                        machine: MockMachineRepository.machineAID),
                                    set(order: 3, weight: 55,
                                        machine: MockMachineRepository.machineBID)]),
        ]
        XCTAssertEqual(m.lastSessionSets(groups, forSlot: 0).map(\.weight), [50])
        // A new machine starts with a fresh baseline.
        let untagged = [HistoricSetGroup(id: UUID(), date: .now,
                                         sets: [set(order: 0, weight: 50)])]
        XCTAssertTrue(m.lastSessionSets(untagged, forSlot: 0).isEmpty)
        // An untagged slot reads only other untagged sets.
        m.selectMachine(nil, forExercise: 0)
        XCTAssertTrue(m.lastSessionSets(groups, forSlot: 0).isEmpty)
    }

    func testRenameMachineTrimsAndUpdatesTheCache() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)
        await m.renameMachine(MockMachineRepository.machineAID, to: "  Left rack  ", forExercise: 0)
        XCTAssertEqual(m.machineName(MockMachineRepository.machineAID, forExercise: 0), "Left rack")
        // The chip reads through the same cache.
        XCTAssertEqual(m.selectedMachineName(forExercise: 0), "Left rack")
    }

    func testRenameMachineRejectsBlankAndUnknownWithoutTouchingState() async {
        let m = model()
        await m.loadSuggestion(forStepIndex: 0)
        await m.renameMachine(MockMachineRepository.machineAID, to: "   ", forExercise: 0)
        XCTAssertEqual(m.machineName(MockMachineRepository.machineAID, forExercise: 0), "Machine A")
        await m.renameMachine(UUID(), to: "Ghost", forExercise: 0)   // unknown id: no-op
        XCTAssertEqual(m.machineOptions(forExercise: 0).map(\.name), ["Machine A", "Machine B"])
    }

    func testAddMachineSelectsIt() async {
        let m = model(history: EmptyHistoryRepository())
        await m.loadSuggestion(forStepIndex: 0)
        let added = await m.addMachine(named: "  Hammer press  ", forExercise: 0)
        XCTAssertEqual(added?.name, "Hammer press")
        XCTAssertEqual(m.selectedMachineID(forExercise: 0), added?.id)
        XCTAssertTrue(m.machineOptions(forExercise: 0).contains { $0.id == added?.id })
        // Blank names are rejected without touching state.
        let blank = await m.addMachine(named: "   ", forExercise: 0)
        XCTAssertNil(blank)
    }

    // The per-slot tags survive a background termination (BAK-265 snapshot).
    func testSnapshotRoundTripsMachineSelections() throws {
        let m = model()
        m.selectMachine(MockMachineRepository.machineBID, forExercise: 0)
        m.selectMachine(nil, forExercise: 1)
        let data = try JSONEncoder().encode(m.snapshot)
        let decoded = try JSONDecoder().decode(ActiveSessionSnapshot.self, from: data)
        XCTAssertEqual(decoded.machineSelections[0], .some(MockMachineRepository.machineBID))
        XCTAssertEqual(decoded.machineSelections[1], .some(nil))

        let restored = model()
        restored.restore(from: decoded)
        XCTAssertEqual(restored.selectedMachineID(forExercise: 0), MockMachineRepository.machineBID)
        XCTAssertNil(restored.selectedMachineID(forExercise: 1))
    }

    // A snapshot written before machine tagging existed must still decode —
    // discarding an in-progress session on update is exactly what BAK-265 is
    // there to prevent.
    func testPreMachineSnapshotDecodesWithEmptySelections() throws {
        let m = model()
        let data = try JSONEncoder().encode(m.snapshot)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "machineSelections")
        let legacy = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(ActiveSessionSnapshot.self, from: legacy)
        XCTAssertTrue(decoded.machineSelections.isEmpty)
    }
}
