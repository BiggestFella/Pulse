import Foundation
import Supabase

/// Encodable rows for the program/workout write graph. Encoded with the client's
/// `convertToSnakeCase` encoder. Optionals are encoded **explicitly** (as `null`,
/// never omitted) so every object in a PostgREST bulk insert carries the same
/// keys — mixed key sets are rejected by the bulk endpoint.
///
/// `order` is synthesized from array position on write (the domain models don't
/// store it); reads sort children back by the `"order"` column.

struct FolderWriteRow: Encodable {
    let id: UUID
    let userId: UUID
    let parentFolderId: UUID?
    let name: String
    let colorToken: String

    enum CodingKeys: String, CodingKey { case id, userId, parentFolderId, name, colorToken }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(userId, forKey: .userId)
        try c.encode(parentFolderId, forKey: .parentFolderId)   // null when nil
        try c.encode(name, forKey: .name)
        try c.encode(colorToken, forKey: .colorToken)
    }
}

/// Updates only the `folder_id` of a workout/program row (explicit null on nil).
struct FolderIDUpdate: Encodable {
    let folderId: Folder.ID?
    enum CodingKeys: String, CodingKey { case folderId }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(folderId, forKey: .folderId)   // null when nil
    }
}

struct ProgramWriteRow: Encodable {
    let id: UUID
    let userId: UUID
    let name: String
    let weeks: Int
    let isActive: Bool
}

struct WorkoutWriteRow: Encodable {
    let id: UUID
    let programId: UUID
    let name: String
    let weekdays: [Int]
    let order: Int
    let targets: [String]
    let restSeconds: Int?
    let notes: String

    enum CodingKeys: String, CodingKey { case id, programId, name, weekdays, order, targets, restSeconds, notes }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(programId, forKey: .programId)
        try c.encode(name, forKey: .name)
        try c.encode(weekdays, forKey: .weekdays)
        try c.encode(order, forKey: .order)
        try c.encode(targets, forKey: .targets)
        try c.encode(restSeconds, forKey: .restSeconds)   // null when nil
        try c.encode(notes, forKey: .notes)
    }
}

struct WorkoutExerciseWriteRow: Encodable {
    let id: UUID
    let workoutId: UUID
    let exerciseId: UUID
    let variationId: UUID?
    let supersetGroup: String?
    let tempo: String?
    let order: Int

    enum CodingKeys: String, CodingKey {
        case id, workoutId, exerciseId, variationId, supersetGroup, tempo, order
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(workoutId, forKey: .workoutId)
        try c.encode(exerciseId, forKey: .exerciseId)
        try c.encode(variationId, forKey: .variationId)       // null when nil
        try c.encode(supersetGroup, forKey: .supersetGroup)   // null when nil
        try c.encode(tempo, forKey: .tempo)                   // null when nil
        try c.encode(order, forKey: .order)
    }
}

struct SetSpecWriteRow: Encodable {
    let id: UUID
    let workoutExerciseId: UUID
    let reps: Int
    let rir: Int
    let type: String
    let order: Int
    let weight: Double?   // planned target in kg; nil → SQL NULL (BAK-235)

    enum CodingKeys: String, CodingKey {
        case id, workoutExerciseId, reps, rir, type, order, weight
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(workoutExerciseId, forKey: .workoutExerciseId)
        try c.encode(reps, forKey: .reps)
        try c.encode(rir, forKey: .rir)
        try c.encode(type, forKey: .type)
        try c.encode(order, forKey: .order)
        try c.encode(weight, forKey: .weight)   // null when nil (bulk insert needs uniform keys)
    }
}

/// One `session_sets` row for writes (insert/upsert). Shared by
/// `SupabaseSessionRepository.appendSet` and `SupabaseSessionWriter.save`,
/// which previously each carried a field-for-field copy — a new column (like
/// `rir` in migration 0006) had to be added in every copy (BAK-231).
/// (`SessionSetReadRow` stays separate: reads carry no `session_id` and decode
/// via the embed.)
struct SessionSetWriteRow: Encodable {
    let id: UUID
    let sessionId: UUID
    let exerciseId: UUID
    let variationId: UUID?
    let reps: Int
    let weight: Double
    let type: String
    let order: Int
    let rir: Int?          // Reps In Reserve; nil → SQL NULL (migration 0006)
    let machineId: UUID?   // machine tag; nil → SQL NULL (migration 0023)

    let loadConvention: LoadConvention
    let templateOrder: Int?
    let partialReps: Int?

    init(set: SessionSet, sessionID: WorkoutSession.ID) {
        self.id = set.id
        self.sessionId = sessionID
        self.exerciseId = set.exerciseID
        self.variationId = set.variationID
        self.reps = set.reps
        self.weight = set.weight
        self.type = set.type.rawValue
        self.order = set.order
        self.rir = set.rir
        self.machineId = set.machineID
        self.loadConvention = set.loadConvention ?? .total
        templateOrder = set.templateOrder
        partialReps = set.partialReps
    }

    enum CodingKeys: String, CodingKey {
        case id, sessionId, exerciseId, variationId, reps, weight, type, order, rir, machineId, loadConvention, templateOrder, partialReps
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(sessionId, forKey: .sessionId)
        try c.encode(exerciseId, forKey: .exerciseId)
        try c.encode(variationId, forKey: .variationId)   // null when nil
        try c.encode(reps, forKey: .reps)
        try c.encode(weight, forKey: .weight)
        try c.encode(type, forKey: .type)
        try c.encode(order, forKey: .order)
        try c.encode(rir, forKey: .rir)                   // null when nil
        try c.encode(loadConvention, forKey: .loadConvention)
        try c.encode(templateOrder, forKey: .templateOrder)
        try c.encode(partialReps, forKey: .partialReps)
        try c.encode(machineId, forKey: .machineId)       // null when nil
    }
}

/// Inserts the exercise/set children of a workout in FK dependency order
/// (workout_exercises → set_specs). Shared by the program and workout
/// repositories so the graph write lives in one place. (The old bulk
/// `insert(_:programID:)` fed saveProgram's delete-and-reinsert and was
/// removed with it — BAK-182.)
struct WorkoutGraphWriter {
    let client: SupabaseClient

    /// Inserts just the exercise/set children for one already-persisted workout row
    /// (FK order: workout_exercises → set_specs). Used by `saveWorkout` and
    /// `saveProgram`, which upsert the parent row itself and replace only the children.
    func insertChildren(of workout: Workout) async throws {
        var exerciseRows: [WorkoutExerciseWriteRow] = []
        var setRows: [SetSpecWriteRow] = []
        for (exIndex, we) in workout.exercises.enumerated() {
            exerciseRows.append(WorkoutExerciseWriteRow(
                id: we.id, workoutId: workout.id, exerciseId: we.exercise.id,
                variationId: we.variationID, supersetGroup: we.supersetGroup,
                tempo: we.tempo?.canonical, order: exIndex))
            for (setIndex, spec) in we.sets.enumerated() {
                setRows.append(SetSpecWriteRow(
                    id: spec.id, workoutExerciseId: we.id, reps: spec.reps,
                    rir: spec.rir, type: spec.type.rawValue, order: setIndex,
                    weight: spec.weight))
            }
        }
        if !exerciseRows.isEmpty {
            try await client.from("workout_exercises").insert(exerciseRows).execute()
        }
        if !setRows.isEmpty {
            try await client.from("set_specs").insert(setRows).execute()
        }
    }
}

// MARK: - Catalog writes (custom exercises)

/// `user_id` is always the signed-in user: RLS rejects any other value, so it is
/// stamped in the repository rather than carried on the domain model.
///
/// `id` is a **suggestion, not an instruction**. `0022_custom_exercises.sql`
/// mints the id of every user-owned catalog row in a BEFORE INSERT trigger —
/// curated ids are publicly derivable, so a client that could choose its own id
/// could squat a future catalog row. It is still sent because it is what makes
/// `upsert(onConflict: "id")` update rather than insert once the row exists; the
/// row these writes *return* is the authority on what the id actually is.
///
/// `defaultVariationId` / `equipment` are encoded **explicitly** (as `null`,
/// never omitted) — clearing a default variation or clearing equipment is a
/// real user edit, so omitting the key (Swift's synthesized `Encodable` uses
/// `encodeIfPresent`, which drops `nil` keys entirely) would make that edit
/// impossible to persist.
///
/// `archivedAt` is deliberately **not** one of these rows' fields at all:
/// archiving/unarchiving is owned exclusively by `archiveExercise`/
/// `archiveVariation`, which write `archived_at` directly. If a save row
/// carried it, every ordinary rename would resend whatever `archivedAt` the
/// in-memory `Exercise`/`Variation` happened to hold (commonly `nil`, since
/// the initializer defaults it) and silently un-archive the row on upsert.
struct ExerciseWriteRow: Encodable {
    let id: UUID
    let userId: UUID
    let name: String
    let muscleGroup: String
    let defaultVariationId: UUID?

    enum CodingKeys: String, CodingKey {
        case id, userId, name, muscleGroup, defaultVariationId
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(userId, forKey: .userId)
        try c.encode(name, forKey: .name)
        try c.encode(muscleGroup, forKey: .muscleGroup)
        try c.encode(defaultVariationId, forKey: .defaultVariationId)   // null when nil
    }
}

struct VariationWriteRow: Encodable {
    let id: UUID
    let exerciseId: UUID
    let userId: UUID
    let name: String
    let equipment: String?

    enum CodingKeys: String, CodingKey {
        case id, exerciseId, userId, name, equipment
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(exerciseId, forKey: .exerciseId)
        try c.encode(userId, forKey: .userId)
        try c.encode(name, forKey: .name)
        try c.encode(equipment, forKey: .equipment)   // null when nil
    }
}

/// `updatedAt` is stamped explicitly on every write: the column's `default now()`
/// only fires on INSERT, and there is no `moddatetime`-style trigger, so an
/// edited note would otherwise keep its original timestamp forever.
struct ExerciseNoteWriteRow: Encodable {
    let userId: UUID
    let exerciseId: UUID
    let text: String
    let updatedAt: Date
}

/// One `machines` row for writes (BAK-311). `archived_at` is never written
/// here — `ArchiveStamp` owns that column, same as exercises/variations.
struct MachineWriteRow: Encodable {
    let id: UUID
    let userId: UUID
    let exerciseId: UUID
    let name: String

    let notes: String
    let loadsKg: [Double]
    let convention: LoadConvention

    init(machine: Machine, userID: UUID) {
        self.id = machine.id
        self.userId = userID
        self.exerciseId = machine.exerciseID
        self.name = machine.name
        self.notes = machine.notes
        self.loadsKg = machine.loadsKg
        self.convention = machine.convention
    }
}

/// Sets `archived_at` on `exercises`/`variations`. The only writer of that
/// column — `saveExercise`/`saveVariation` never touch it (see the doc comment
/// on `ExerciseWriteRow` above).
struct ArchiveStamp: Encodable {
    let archivedAt: Date
}
