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
    /// True when this variation is one the user created (a non-null `user_id`
    /// server-side). The owning user id itself never reaches the domain layer.
    var isCustom: Bool = false
    /// Set when the user archives it: hidden from pick lists, still rendered
    /// wherever a workout or logged set already references it.
    var archivedAt: Date? = nil

    var usesDumbbells: Bool {
        let label = (equipment ?? name).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["dumbbell", "dumbbells", "db", "dbs"].contains(label)
    }

    private enum CodingKeys: String, CodingKey { case id, name, equipment, isCustom, archivedAt }

    init(id: UUID = UUID(), name: String, equipment: String? = nil,
         isCustom: Bool = false, archivedAt: Date? = nil) {
        self.id = id; self.name = name; self.equipment = equipment
        self.isCustom = isCustom; self.archivedAt = archivedAt
    }

    /// Hand-written so an `ActiveSessionSnapshot` written to disk by an older
    /// build of this app (before custom variations existed) still decodes via
    /// `FileActiveSessionStore` instead of throwing on the missing keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        equipment = try c.decodeIfPresent(String.self, forKey: .equipment)
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
    }
}

struct Exercise: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var muscleGroup: String
    var variations: [Variation]
    var defaultVariationID: Variation.ID?
    /// True when the user created this exercise. Curated catalog rows are false.
    var isCustom: Bool = false
    var archivedAt: Date? = nil
    /// The signed-in user's private note for this exercise — available on curated
    /// exercises too (it is stored per-user in `exercise_notes`, not on the row).
    var notes: String? = nil

    func allowsMachineTagging(for variationID: Variation.ID?) -> Bool {
        variations.first { $0.id == variationID }?.usesDumbbells != true
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, muscleGroup, variations, defaultVariationID, isCustom, archivedAt, notes
    }

    init(id: UUID = UUID(), name: String, muscleGroup: String,
         variations: [Variation], defaultVariationID: Variation.ID? = nil,
         isCustom: Bool = false, archivedAt: Date? = nil, notes: String? = nil) {
        self.id = id; self.name = name; self.muscleGroup = muscleGroup
        self.variations = variations; self.defaultVariationID = defaultVariationID
        self.isCustom = isCustom; self.archivedAt = archivedAt; self.notes = notes
    }

    /// See `Variation.init(from:)` — tolerant of an `ActiveSessionSnapshot`
    /// written before these three keys existed, so an in-progress workout
    /// survives an app update via `FileActiveSessionStore`. `variations` stays
    /// required: every historical writer emitted it, and treating a genuinely
    /// truncated payload as "no variations" instead of letting decode throw
    /// would defeat `FileActiveSessionStore.load()`'s corrupt-file discard.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        muscleGroup = try c.decode(String.self, forKey: .muscleGroup)
        variations = try c.decode([Variation].self, forKey: .variations)
        defaultVariationID = try c.decodeIfPresent(UUID.self, forKey: .defaultVariationID)
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }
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

/// One physical machine a user has defined for an exercise (BAK-311). Strictly
/// per-user and per-exercise; never curated. Weight across different machines
/// isn't directly comparable (each stack calibrates differently), so logged
/// sets can carry a machine tag. Archived (never deleted) so historical tags
/// keep resolving to a name; the optional identification photo lives on-device
/// in `MachinePhotoStoring`, keyed by `id` — never in this model.
struct Machine: Codable, Equatable, Identifiable {
    var id = UUID()
    var exerciseID: Exercise.ID
    var name: String
    var archivedAt: Date? = nil
    var notes = ""
    /// Empty for freely loadable equipment. Stored canonically in kg.
    var loadsKg: [Double] = []
    var convention: LoadConvention = .total
    /// Written only by an explicit preference change.
    var preferredAt: Date?
}

enum LoadConvention: String, Codable, CaseIterable {
    case total, perHand = "per_hand", perLeg = "per_leg"

    var label: String {
        switch self {
        case .total: "Total load and reps"
        case .perHand: "Load and reps per hand"
        case .perLeg: "Load and reps per leg"
        }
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
    /// Which physical machine the set was performed on (BAK-311). `nil` = not
    /// tagged (legacy rows, watch-logged sets, exercises with no machines).
    /// Optional-typed so pre-0023 rows and old snapshots/buffers decode to nil.
    var machineID: Machine.ID? = nil
    /// Legacy sets used the total-load convention.
    var loadConvention: LoadConvention? = nil
    /// Position in the original prescription. Nil for unplanned work and legacy rows.
    var templateOrder: Int? = nil
    /// Additional lengthened partials explicitly confirmed by the lifter.
    var partialReps: Int? = nil
}

extension SessionSet {
    var countsAsDirectWorkingSet: Bool { reps > 0 && (type == .working || type == .amrap || type == .failure) }

    /// Preserve the performed identity, sequence, prescription and effort metadata.
    func applyingCorrection(_ changes: SessionSet) -> SessionSet {
        var result = self
        result.exerciseID = changes.exerciseID
        result.variationID = changes.variationID
        result.machineID = changes.machineID
        result.loadConvention = changes.loadConvention ?? result.loadConvention
        result.weight = changes.weight
        result.reps = changes.reps
        result.partialReps = changes.partialReps
        return result
    }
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
    /// Nil on historical logs. Shortened sessions count only by explicit choice.
    var countsTowardRotation: Bool? = nil
}
