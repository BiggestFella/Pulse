import Foundation

/// Deterministic sample workout for the active flow: straight exercises, one
/// superset pair, and a bodyweight-to-failure finisher — enough to drive every
/// screen state (warmup / working / dropset / amrap / failure). Named distinctly
/// from BAK-6's `SampleData` (the data-layer catalog world).
enum ActiveWorkoutSample {
    static let bench = Exercise(name: "Flat Machine Press", muscleGroup: "Chest",
                                variations: [Variation(name: "Wide", equipment: nil)])
    static let incline = Exercise(name: "Incline DB Press", muscleGroup: "Chest", variations: [])
    static let triCable = Exercise(name: "Tricep Cable Ext.", muscleGroup: "Triceps",
                                   variations: [Variation(name: "Rope", equipment: nil)])
    static let latRaise = Exercise(name: "Single Arm Lateral Raise", muscleGroup: "Shoulders",
                                   variations: [Variation(name: "Cable", equipment: nil)])
    static let pushup = Exercise(name: "Tricep Pushup", muscleGroup: "Triceps", variations: [])

    static let workout = Workout(
        name: "Chest & Tris", weekdays: [1], order: 0,
        exercises: [
            WorkoutExercise(exercise: bench, variationID: bench.variations.first?.id,
                            supersetGroup: nil,
                            sets: [SetSpec(reps: 15, rir: 3, type: .warmup),
                                   SetSpec(reps: 12, rir: 2, type: .working),
                                   SetSpec(reps: 10, rir: 1, type: .working),
                                   SetSpec(reps: 8,  rir: 0, type: .working)]),
            WorkoutExercise(exercise: incline, variationID: nil, supersetGroup: nil,
                            sets: [SetSpec(reps: 12, rir: 2, type: .working),
                                   SetSpec(reps: 10, rir: 1, type: .dropset)]),
            WorkoutExercise(exercise: triCable, variationID: triCable.variations.first?.id,
                            supersetGroup: "ss1",
                            sets: [SetSpec(reps: 12, rir: 2, type: .working),
                                   SetSpec(reps: 12, rir: 1, type: .working)]),
            WorkoutExercise(exercise: latRaise, variationID: latRaise.variations.first?.id,
                            supersetGroup: "ss1",
                            sets: [SetSpec(reps: 15, rir: 2, type: .working),
                                   SetSpec(reps: 15, rir: 1, type: .amrap)]),
            WorkoutExercise(exercise: pushup, variationID: nil, supersetGroup: nil,
                            sets: [SetSpec(reps: 0, rir: 0, type: .failure)]),
        ])
}

struct MockSwapAlternativesRepository: SwapCatalogProviding {
    /// A multi-muscle catalog so the Swap picker shows several groups and
    /// "All" / search reach exercises outside the current exercise's group.
    func catalog() async throws -> [Exercise] {
        [Exercise(name: "Barbell Bench", muscleGroup: "Chest", variations: []),
         Exercise(name: "Cable Fly", muscleGroup: "Chest", variations: []),
         Exercise(name: "Pec Deck", muscleGroup: "Chest", variations: []),
         Exercise(name: "Skullcrusher", muscleGroup: "Triceps", variations: []),
         Exercise(name: "Overhead Ext.", muscleGroup: "Triceps", variations: []),
         Exercise(name: "Lateral Raise", muscleGroup: "Shoulders", variations: []),
         Exercise(name: "Lat Pulldown", muscleGroup: "Back", variations: []),
         Exercise(name: "Barbell Row", muscleGroup: "Back", variations: []),
         Exercise(name: "Back Squat", muscleGroup: "Legs", variations: []),
         Exercise(name: "Romanian Deadlift", muscleGroup: "Legs", variations: []),
         Exercise(name: "Leg Press", muscleGroup: "Legs",
                  variations: [Variation(name: "45°", equipment: nil),
                               Variation(name: "Horizontal", equipment: nil)])]
    }
}

struct MockHistoryRepository: HistoryRepository {
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        // `order` values are realistic *global* step indices (production `logSet`
        // stamps the workout-wide step index, not a per-exercise 0-based one), as
        // if this exercise came mid-workout — nothing may compare them against a
        // per-exercise set index (BAK-207). Two sessions so the History sheet's
        // per-session date + tint grouping is exercisable under `-uiMock`
        // (BAK-310); the flattened `recentSets` view reads exactly as before.
        // EVERY set is tagged with MockMachineRepository's first machine so the
        // last-used default and history tags are exercisable (BAK-311) while
        // machine-scoped filtering stays a no-op under `-uiMock` — a partial
        // tagging dropped the untagged 62.5 top set from the scoped slice and
        // shifted seed weights every pre-existing UI test relies on (deep
        // review, B1).
        [HistoricSetGroup(
            id: UUID(), date: Date.now.addingTimeInterval(-2 * 86_400),
            sets: [SessionSet(exerciseID: exerciseID, order: 4, reps: 10, weight: 55, type: .working,
                              machineID: MockMachineRepository.machineAID),
                   SessionSet(exerciseID: exerciseID, order: 5, reps: 8,  weight: 60, type: .working,
                              machineID: MockMachineRepository.machineAID)]),
         HistoricSetGroup(
            id: UUID(), date: Date.now.addingTimeInterval(-4 * 86_400),
            sets: [SessionSet(exerciseID: exerciseID, order: 6, reps: 6,  weight: 62.5, type: .working,
                              machineID: MockMachineRepository.machineAID)])]
    }
}

/// Machines for the `-uiMock` active flow (BAK-311): every exercise answers
/// with the same two machines, so the machine chip/picker is exercisable no
/// matter which weekday's workout the mock resolves or what the test swaps to
/// (the swap catalog mints fresh exercise ids per launch, so per-id seeding
/// can't work here). Ids are stable within a launch — part of the contract
/// with `MockHistoryRepository`'s tagged sets. A class so quick-adds from the
/// picker sheet persist for the session.
@MainActor
final class MockMachineRepository: MachineRepository {
    static let machineAID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
    static let machineBID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!

    private var added: [Exercise.ID: [Machine]] = [:]
    private var archived: Set<Machine.ID> = []

    func machines(forExercise exerciseID: Exercise.ID) async throws -> [Machine] {
        let standard = [Machine(id: Self.machineAID, exerciseID: exerciseID, name: "Machine A"),
                        Machine(id: Self.machineBID, exerciseID: exerciseID, name: "Machine B")]
        let extras = added[exerciseID] ?? []
        // A save whose id matches a standard machine is an override (rename),
        // not an extra row — ids must stay unique per exercise.
        let overridden = standard.map { std in extras.first { $0.id == std.id } ?? std }
        let created = extras.filter { extra in !standard.contains { $0.id == extra.id } }
        return (overridden + created).map { m in
            var m = m
            if archived.contains(m.id) { m.archivedAt = m.archivedAt ?? .now }
            return m
        }
    }

    func saveMachine(_ machine: Machine) async throws -> Machine {
        var list = added[machine.exerciseID] ?? []
        if let i = list.firstIndex(where: { $0.id == machine.id }) {
            list[i] = machine
        } else {
            list.append(machine)
        }
        added[machine.exerciseID] = list
        return machine
    }

    func archiveMachine(id: Machine.ID) async throws {
        archived.insert(id)
    }
}

/// Many sessions' worth of sets for every exercise — what an established lift
/// actually looks like through `SessionHistory` (up to `sessionLimit` sessions,
/// flattened). Gated behind `-uiTestLongHistory` so only the History sheet's
/// scrolling test sees it: the sheet used to overflow and clip itself on a
/// history this size (BAK-312).
struct LongHistoryRepository: HistoryRepository {
    /// Enough rows to overflow the sheet at either detent on any iPhone. The
    /// scrolling test addresses the last row by index, so this count is part of
    /// the contract with `ActiveWorkoutFlowTests`.
    static let setCount = 30

    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        // The leading sessions match MockHistoryRepository so progression
        // suggestions and warmup seeding behave identically under either mock
        // (positional slot matching only reads the first sets, BAK-207); the rest
        // are older three-set sessions, descending in weight and receding two
        // days per session, so the sheet's per-session dates/tints stay visible
        // all the way down the scroll (BAK-310).
        var groups = try await MockHistoryRepository().recentSetGroups(exerciseID: exerciseID)
        let recentCount = groups.reduce(0) { $0 + $1.sets.count }
        var date = groups.last?.date ?? .now
        for start in stride(from: recentCount, to: Self.setCount, by: 3) {
            let sets = (start..<min(start + 3, Self.setCount)).map { i in
                SessionSet(exerciseID: exerciseID, order: 4 + i,
                           reps: 12 - (i % 6), weight: 60 - Double(i % 5) * 2.5, type: .working)
            }
            date = date.addingTimeInterval(-2 * 86_400)
            groups.append(HistoricSetGroup(id: UUID(), date: date, sets: sets))
        }
        return groups
    }
}

/// History where the most-recent session hit the working target at a known
/// weight — used to assert `progressionSuggestion` bumps by the increment.
struct MetTargetHistoryRepository: HistoryRepository {
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        // The first working slot is planned at 12 reps; "met" → 12 @ 60. `order`
        // carries realistic global step indices (see MockHistoryRepository) so
        // slot matching can only work positionally (BAK-207).
        [HistoricSetGroup(
            id: UUID(), date: Date.now.addingTimeInterval(-2 * 86_400),
            sets: [SessionSet(exerciseID: exerciseID, order: 4, reps: 15, weight: 40, type: .warmup),
                   SessionSet(exerciseID: exerciseID, order: 5, reps: 12, weight: 60, type: .working),
                   SessionSet(exerciseID: exerciseID, order: 6, reps: 10, weight: 60, type: .working),
                   SessionSet(exerciseID: exerciseID, order: 7, reps: 8,  weight: 60, type: .working)])]
    }
}

/// History repo with nothing logged yet — drives the "no suggestion" path.
struct EmptyHistoryRepository: HistoryRepository {
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] { [] }
}

final class MockSessionWriter: SessionWriter {
    private let store: MockStore?
    init(store: MockStore? = nil) { self.store = store }
    private(set) var saved: [WorkoutSession] = []
    private(set) var attempts: Int = 0
    /// When set, the next `save` throws this instead of recording, then clears
    /// itself — drives the save-failure-then-retry path (BAK-31).
    var failOnce: Error?
    /// When set, every `save` throws — a persistently offline writer.
    var failAlways: Error?

    func save(_ session: WorkoutSession) async throws {
        attempts += 1
        if let err = failAlways { throw err }
        if let err = failOnce { failOnce = nil; throw err }
        saved.removeAll { $0.id == session.id }
        saved.append(session)
        if let store {
            await MainActor.run {
                store.sessions.removeAll { $0.id == session.id }
                store.sessions.append(session)
            }
        }
    }
}
