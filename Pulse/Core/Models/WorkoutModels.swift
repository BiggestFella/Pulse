import Foundation

enum SetType: String, Codable, CaseIterable {
    case working, warmup, dropset, failure, amrap
}

struct SetSpec: Codable, Equatable, Identifiable {
    var id = UUID()
    var reps: Int
    var rir: Int
    var type: SetType
    /// Planned weight target in canonical kilograms (BAK-235). `nil` = no
    /// target prescribed — never store 0 (a zero/empty entry clears the
    /// target; bodyweight work simply prescribes no weight). Display/input
    /// converts through `Units` (BAK-239); storage stays kg.
    var weight: Double? = nil
}

struct Variation: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var equipment: String?
}

struct Exercise: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var muscleGroup: String
    var variations: [Variation]
    var defaultVariationID: Variation.ID?
}

struct WorkoutExercise: Codable, Equatable, Identifiable {
    var id = UUID()
    var exercise: Exercise
    var variationID: Variation.ID?
    var supersetGroup: String?   // shared tag groups superset members
    /// Optional per-exercise tempo prescription (e.g. 3-1-1-0). `nil` = none
    /// prescribed; behaviour is identical to today. Persisted as the canonical
    /// string in a single nullable `workout_exercises.tempo` column.
    var tempo: Tempo? = nil
    var sets: [SetSpec]
}

struct Workout: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var weekdays: [Int] = []     // 1...7 (Mon…Sun), empty = unscheduled
    var order: Int
    var exercises: [WorkoutExercise]
    var targets: [MuscleGroup] = []
    var restSeconds: Int? = nil   // per-workout rest override; nil = global default
    var notes: String = ""
}

struct Program: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var weeks: Int
    var isActive: Bool = false
    var workouts: [Workout]
}

extension Program {
    /// "Push / Pull / Legs" → "PPL"; single-word names return themselves.
    /// Shared by the Session Detail receipt and the History program chip
    /// (BAK-232 — was duplicated/hardcoded per screen).
    var abbreviatedName: String {
        let words = name.split(whereSeparator: { $0 == "/" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard words.count >= 2 else { return name }
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

/// A logged set — actual performance against a Workout. `exerciseID` lets logged
/// sets group per-exercise (Session Detail, History, PR derivation); `order`
/// mirrors the SQL `"order"` column so round-trips preserve sequence.
struct SessionSet: Codable, Equatable, Identifiable {
    var id = UUID()
    var exerciseID: Exercise.ID
    /// Which variation was performed (the unit users log/see). Parent `exerciseID`
    /// is grouping only. Defaulted so older call sites compile; the app sets it.
    var variationID: Variation.ID? = nil
    var order: Int
    var reps: Int
    var weight: Double            // kilograms (v1 is kg-only)
    var type: SetType
    /// Reps In Reserve at this set's completion. `nil` = not recorded (legacy
    /// rows and the fast log path that never opens the selector). Matches the
    /// planned `SetSpec.rir` vocabulary (RIR, not RPE).
    var rir: Int? = nil
}

struct WorkoutSession: Codable, Equatable, Identifiable {
    var id = UUID()
    /// The workout template this session was logged against. Optional because
    /// history outlives template deletion (BAK-211): `sessions.workout_id` is
    /// `on delete set null`, so old sessions read back with `nil` here.
    var workoutID: Workout.ID?
    /// Workout name snapshotted at logging time (`sessions.workout_name`), so
    /// History/Session Detail still read sensibly after the template is gone.
    /// Display should prefer this over a live template lookup. `nil` on rows
    /// written before the BAK-211 migration (and on old buffered sessions —
    /// optional-with-default keeps their Codable decode working).
    var workoutName: String? = nil
    var startedAt: Date
    var endedAt: Date?
    var sets: [SessionSet]
}
