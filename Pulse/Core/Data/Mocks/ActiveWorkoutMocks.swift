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
                               Variation(name: "Horizontal", equipment: nil)]),
         Exercise(name: "Incline Chest Press", muscleGroup: "Chest",
                  variations: [Variation(name: "Smith", equipment: "Smith Machine"),
                               Variation(name: "DBs", equipment: "Dumbbells")])]
    }
}

actor MockHistoryRepository: HistoryRepository {
    private let tagged: Bool
    private let minimumRows: Int
    private var groups: [Exercise.ID: [HistoricSetGroup]] = [:]
    private let store: MockStore?
    init(tagged: Bool = false, minimumRows: Int = 0, store: MockStore? = nil) {
        self.store = store
        self.tagged = tagged
        self.minimumRows = minimumRows
    }

    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        if let cached = groups[exerciseID] { return cached }
        let variation = ActiveWorkoutSample.workout.exercises.first { $0.exercise.id == exerciseID }?.variationID
            ?? SampleData.exercises.first { $0.id == exerciseID }?.defaultVariationID
        let a = tagged ? MockMachineRepository.fixtureID(for: exerciseID, backup: false) : nil
        func set(_ order: Int, _ reps: Int, _ kg: Double, _ machine: UUID?) -> SessionSet {
            SessionSet(exerciseID: exerciseID, variationID: variation, order: order,
                       reps: reps, weight: kg, type: .working, machineID: machine)
        }
        var sample = [HistoricSetGroup(id: UUID(), date: .now.addingTimeInterval(-2 * 86_400),
                                       sets: [set(4, 10, 55, a), set(5, 8, 60, a)]),
                      HistoricSetGroup(id: UUID(), date: .now.addingTimeInterval(-4 * 86_400),
                                       sets: [set(6, 6, 62.5, a)])]
        if tagged {
            var backup = set(4, 12, 19, MockMachineRepository.fixtureID(for: exerciseID, backup: true))
            backup.loadConvention = .perHand
            sample.append(HistoricSetGroup(id: UUID(), date: .now.addingTimeInterval(-8 * 86_400),
                                           sets: [backup, set(5, 10, 28, nil)]))
        }
        let count = sample.reduce(0) { $0 + $1.sets.count }
        var date = sample.last?.date ?? .now
        for start in stride(from: count, to: minimumRows, by: 3) {
            let sets = (start..<min(start + 3, minimumRows)).map { index in
                set(index + 4, 12 - index % 6, 60 - Double(index % 5) * 2.5, nil)
            }
            date = date.addingTimeInterval(-2 * 86_400)
            sample.append(HistoricSetGroup(id: UUID(), date: date, sets: sets))
        }
        groups[exerciseID] = sample
        return sample
    }

    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws {
        let history = try await recentSetGroups(exerciseID: exerciseID)
        guard machine.exerciseID == exerciseID, machine.archivedAt == nil,
              history.first(where: { $0.id == sessionID })?.sets.contains(where: {
                  $0.id == setID && $0.machineID == nil
              }) == true else { throw RepositoryError.notFound }
        if let store {
            try await MainActor.run {
                // Generated history fixtures have no backing session. Real mock
                // sessions share the same guard as the database update.
                guard let s = store.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
                guard let index = store.sessions[s].sets.firstIndex(where: {
                    $0.id == setID && $0.exerciseID == exerciseID && $0.machineID == nil
                }) else { throw RepositoryError.notFound }
                store.sessions[s].sets[index].machineID = machine.id
                store.sessions[s].sets[index].loadConvention = machine.convention
            }
        }
        // Re-read after crossing actors; another tag may already have won.
        guard var current = groups[exerciseID], let group = current.firstIndex(where: { $0.id == sessionID }),
              let index = current[group].sets.firstIndex(where: { $0.id == setID && $0.machineID == nil })
        else { throw RepositoryError.notFound }
        current[group].sets[index].machineID = machine.id
        current[group].sets[index].loadConvention = machine.convention
        groups[exerciseID] = current
    }

    func record(_ session: WorkoutSession) async throws {
        for exercise in Array(groups.keys) { groups[exercise]?.removeAll { $0.id == session.id } }
        for (exerciseID, sets) in Dictionary(grouping: session.sets, by: \.exerciseID) {
            var history = try await recentSetGroups(exerciseID: exerciseID)
            history.insert(HistoricSetGroup(id: session.id, date: session.startedAt, sets: sets), at: 0)
            groups[exerciseID] = history
        }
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
    nonisolated static func fixtureID(for exerciseID: UUID, backup: Bool) -> UUID {
        var bytes = exerciseID.uuid
        bytes.15 ^= backup ? 2 : 1
        return UUID(uuid: bytes)
    }

    nonisolated static var machineAID: UUID { fixtureID(for: ActiveWorkoutSample.bench.id, backup: false) }
    nonisolated static var machineBID: UUID { fixtureID(for: ActiveWorkoutSample.bench.id, backup: true) }

    private var added: [Exercise.ID: [Machine]] = [:]
    private var archived: Set<Machine.ID> = []

    func machines(forExercise exerciseID: Exercise.ID) async throws -> [Machine] {
        let standard = [Machine(id: Self.fixtureID(for: exerciseID, backup: false), exerciseID: exerciseID, name: "Machine A", preferredAt: .distantPast),
                        Machine(id: Self.fixtureID(for: exerciseID, backup: true), exerciseID: exerciseID, name: "Machine B", notes: "Cable stack",
                                loadsKg: [11, 19, 31], convention: .perHand)]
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

    func prefer(_ id: Machine.ID, for exerciseID: Exercise.ID) async throws {
        let options = try await machines(forExercise: exerciseID)
        guard var machine = options.first(where: { $0.id == id && $0.archivedAt == nil })
        else { throw RepositoryError.notFound }
        machine.preferredAt = .now
        _ = try await saveMachine(machine)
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

    private let backing = MockHistoryRepository(tagged: true, minimumRows: setCount)

    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        try await backing.recentSetGroups(exerciseID: exerciseID)
    }

    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws {
        try await backing.tagUntaggedSet(setID, sessionID: sessionID, exerciseID: exerciseID, machine: machine)
    }
}

/// History where the most-recent session hit the working target at a known
/// weight — used to assert `progressionSuggestion` bumps by the increment.
struct MetTargetHistoryRepository: HistoryRepository {
    var variationID: UUID? = ActiveWorkoutSample.bench.variations.first?.id
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        // The first working slot is planned at 12 reps; "met" → 12 @ 60. `order`
        // carries realistic global step indices (see MockHistoryRepository) so
        // slot matching can only work positionally (BAK-207).
        [HistoricSetGroup(
            id: UUID(), date: Date.now.addingTimeInterval(-2 * 86_400),
            sets: [SessionSet(exerciseID: exerciseID, variationID: variationID, order: 4, reps: 15, weight: 40, type: .warmup),
                   SessionSet(exerciseID: exerciseID, variationID: variationID, order: 5, reps: 12, weight: 60, type: .working),
                   SessionSet(exerciseID: exerciseID, variationID: variationID, order: 6, reps: 10, weight: 60, type: .working),
                   SessionSet(exerciseID: exerciseID, variationID: variationID, order: 7, reps: 8,  weight: 60, type: .working)])]
    }
}

/// History repo with nothing logged yet — drives the "no suggestion" path.
struct EmptyHistoryRepository: HistoryRepository {
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] { [] }
}

final class MockSessionWriter: SessionWriter {
    var workoutHistory: MockHistoryRepository?
    var onSave: ((WorkoutSession) -> Void)?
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
        try await workoutHistory?.record(session)
        saved.removeAll { $0.id == session.id }
        saved.append(session)
        onSave?(session)
    }
}
