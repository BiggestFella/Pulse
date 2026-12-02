import Foundation

enum TrainingMuscle: String, Codable, CaseIterable, Identifiable {
    case quads = "Quads", hamstrings = "Hamstrings", calves = "Calves", glutes = "Glutes"
    case adductors = "Adductors", abductors = "Abductors", abs = "Abs"
    case sideDelts = "Side delts", rearDelts = "Rear delts", frontDelts = "Front delts"
    case chest = "Chest", back = "Back", biceps = "Biceps", triceps = "Triceps"
    var id: Self { self }

    /// Suggested primary muscles for the seeded catalog. An explicit per-exercise
    /// choice takes precedence, including for compound or custom movements.
    static func primary(for exercise: Exercise, settings: CoverageSettings) -> Self? {
        if let chosen = settings.attributions[exercise.id.uuidString] { return Self(rawValue: chosen) }
        switch exercise.name.lowercased() {
        case "leg extension", "vertical leg press", "horizontal leg press", "leg press", "smith squat",
             "hack squat", "split squat", "bulgarian split squat", "walking lunge", "squat": return .quads
        case "leg curl", "seated leg curl", "lying leg curl", "romanian deadlift": return .hamstrings
        case "calf raise", "seated calf raise", "standing calf raise": return .calves
        case "hip thrust", "glute bridge": return .glutes
        case "hip adduction machine": return .adductors
        case "hip abduction machine": return .abductors
        case "lateral raise", "cable lateral raise": return .sideDelts
        case "rear delt swing", "reverse pec deck", "rear delt fly": return .rearDelts
        case "front raise", "shoulder press": return .frontDelts
        case "crunch", "cable crunch", "machine crunch", "hanging leg raise": return .abs
        default: return Self(rawValue: exercise.muscleGroup)
        }
    }
}

enum CoverageTrialMode: String, Codable, CaseIterable, Identifiable {
    case planned = "Planned workout alone"
    case shortfall = "Set shortfall"
    case recency = "Set shortfall and time since training"
    var id: Self { self }
}

struct CoverageSettings: Codable, Equatable {
    var targets: [String: Int] = [:]              // weekly direct sets, chosen by the lifter
    var attributions: [String: String] = [:]     // exercise UUID → primary muscle
    var mode: CoverageTrialMode = .planned
    var minimumShortfall = 1
    var minimumDays = 3
    var lookbackDays = 7
}

struct MuscleCoverage: Equatable {
    var sets = 0
    var lastTrained: Date?
    var daysSince: Int?
}

enum CoverageCalculator {
    static func summarize(sessions: [WorkoutSession], exercises: [Exercise], settings: CoverageSettings,
                          asOf: Date, calendar: Calendar) -> [TrainingMuscle: MuscleCoverage] {
        let attribution = Dictionary(exercises.compactMap { exercise in
            TrainingMuscle.primary(for: exercise, settings: settings).map { (exercise.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        let today = calendar.startOfDay(for: asOf)
        let start = calendar.date(byAdding: .day, value: -settings.lookbackDays, to: today) ?? today
        var counts: [TrainingMuscle: MuscleCoverage] = [:]
        var credited = Set<UUID>()
        for session in sessions where session.endedAt != nil && session.startedAt <= asOf {
            for set in session.sets where set.countsAsDirectWorkingSet {
                guard let muscle = attribution[set.exerciseID], credited.insert(set.id).inserted else { continue }
                var entry = counts[muscle] ?? MuscleCoverage()
                if session.startedAt >= start { entry.sets += 1 }
                if entry.lastTrained.map({ $0 < session.startedAt }) ?? true {
                    entry.lastTrained = session.startedAt
                    entry.daysSince = calendar.dateComponents([.day], from: calendar.startOfDay(for: session.startedAt),
                                                              to: calendar.startOfDay(for: asOf)).day
                }
                counts[muscle] = entry
            }
        }
        return counts
    }

    static func target(for muscle: TrainingMuscle, settings: CoverageSettings) -> Int {
        let weekly = settings.targets[muscle.rawValue] ?? 0
        return Int(ceil(Double(weekly) * Double(settings.lookbackDays) / 7))
    }

    static func candidate(_ counts: [TrainingMuscle: MuscleCoverage], settings: CoverageSettings) -> TrainingMuscle? {
        guard settings.mode != .planned else { return nil }
        func shortfall(_ muscle: TrainingMuscle) -> Int { target(for: muscle, settings: settings) - (counts[muscle]?.sets ?? 0) }
        func age(_ muscle: TrainingMuscle) -> Int { counts[muscle]?.daysSince ?? -1 }
        return TrainingMuscle.allCases.filter {
            shortfall($0) >= settings.minimumShortfall && (settings.mode == .shortfall || age($0) >= settings.minimumDays)
        }.sorted {
            if settings.mode == .recency && age($0) != age($1) { return age($0) > age($1) }
            if shortfall($0) != shortfall($1) { return shortfall($0) > shortfall($1) }
            return $0.rawValue < $1.rawValue
        }.first
    }
}

/// Each option is a session copy. Previewing it has no schedule or template side effects.
struct CoverageOption: Identifiable {
    enum Kind: String, Codable { case switchWorkout, addSet, substitute }
    let kind: Kind
    let title: String
    let workout: Workout
    var id: Kind { kind }

    static func options(for muscle: TrainingMuscle, planned: Workout, workouts: [Workout],
                        exercises: [Exercise], settings: CoverageSettings) -> [Self] {
        func targets(_ exercise: Exercise) -> Bool { TrainingMuscle.primary(for: exercise, settings: settings) == muscle }
        func hasWorkingSets(_ item: WorkoutExercise) -> Bool { item.sets.contains { [.working, .amrap, .failure].contains($0.type) } }
        var choices: [Self] = []
        if let alt = workouts.first(where: { $0.id != planned.id && $0.exercises.contains { targets($0.exercise) && hasWorkingSets($0) } }) {
            choices.append(Self(kind: .switchWorkout, title: "Switch to \(alt.name)", workout: alt))
        }
        if let i = planned.exercises.firstIndex(where: { targets($0.exercise) && hasWorkingSets($0) }),
           let example = planned.exercises[i].sets.last(where: { [.working,.amrap,.failure].contains($0.type) }) {
            var copy = planned
            copy.exercises[i].sets.append(SetSpec(reps: example.reps, rir: example.rir, type: .working, weight: example.weight))
            choices.append(Self(kind: .addSet, title: "Add a set of \(copy.exercises[i].exercise.name)", workout: copy))
        }
        let existing = Set(planned.exercises.map(\.exercise.id))
        if let replacement = exercises.first(where: { $0.archivedAt == nil && !existing.contains($0.id) && targets($0) }),
           let i = planned.exercises.lastIndex(where: { !targets($0.exercise) && hasWorkingSets($0) }) {
            var copy = planned
            let previous = copy.exercises[i].exercise.name
            let slot = copy.exercises[i]
            // A substituted exercise never inherits the original movement's weight or tempo.
            let sets = slot.sets.map { SetSpec(reps: $0.reps, rir: $0.rir, type: $0.type) }
            copy.exercises[i] = WorkoutExercise(id: slot.id, exercise: replacement, variationID: replacement.defaultVariationID,
                                                supersetGroup: slot.supersetGroup, sets: sets)
            choices.append(Self(kind: .substitute, title: "Swap \(previous) for \(replacement.name)", workout: copy))
        }
        return choices
    }
}

struct CoverageResponse: Codable, Identifiable {
    enum Decision: String, Codable { case accepted, ignored, dismissed }
    var id = UUID()
    var date: Date
    var planned: UUID
    var mode: CoverageTrialMode
    var muscle: TrainingMuscle?
    var sets: Int
    var target: Int
    var lastTrained: Date?
    var lookbackDays: Int
    var minimumShortfall: Int
    var minimumDays: Int
    var decision: Decision
    var action: String
    var reason: String
}
