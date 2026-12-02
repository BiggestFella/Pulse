import Foundation

/// Codable row DTOs mirroring the Postgres tables + embedded selects. Decoded with
/// `SupabaseDecoding.decoder` (snake_case → camelCase), then mapped to domain models.
/// One file for now; split if it grows.

struct VariationRow: Codable {
    let id: UUID
    let name: String
    let equipment: String?
    let userId: UUID?          // user_id — nil = curated
    let archivedAt: Date?      // archived_at

    func toModel() -> Variation {
        Variation(id: id, name: name, equipment: equipment,
                  isCustom: userId != nil, archivedAt: archivedAt)
    }
}

/// The caller's private note, embedded from `exercise_notes`. RLS limits the
/// embed to the signed-in user's row, so the array is 0 or 1 element.
struct ExerciseNoteRow: Codable {
    let text: String
}

struct FolderRecord: Codable {
    let id: UUID
    let parentFolderId: UUID?   // parent_folder_id
    let name: String
    let colorToken: String      // color_token
    func toModel() -> Folder {
        Folder(id: id, name: name,
               color: FolderColor(rawValue: colorToken) ?? .default,
               parentID: parentFolderId)
    }
}

struct ExerciseRow: Codable {
    let id: UUID
    let name: String
    let muscleGroup: String              // muscle_group
    let defaultVariationId: UUID?        // default_variation_id
    let userId: UUID?                    // user_id — nil = curated
    let archivedAt: Date?                // archived_at
    let variations: [VariationRow]?      // embed: variations(*)
    let exerciseNotes: [ExerciseNoteRow]? // embed: exercise_notes(text)

    func toModel() -> Exercise {
        Exercise(id: id,
                 name: name,
                 muscleGroup: muscleGroup,
                 variations: (variations ?? []).map { $0.toModel() },
                 defaultVariationID: defaultVariationId,
                 isCustom: userId != nil,
                 archivedAt: archivedAt,
                 notes: exerciseNotes?.first?.text)
    }
}

// MARK: - Session reads

struct SessionSetReadRow: Codable {
    let id: UUID
    let exerciseId: UUID
    let variationId: UUID?
    let reps: Int
    let weight: Double
    let type: String
    let order: Int
    let rir: Int?          // nullable; legacy rows (pre-0006) decode to nil
    let machineId: UUID?   // nullable; untagged/pre-0023 rows decode to nil
    let loadConvention: LoadConvention?
    var templateOrder: Int? = nil
    var partialReps: Int? = nil
    func toModel() -> SessionSet {
        SessionSet(id: id, exerciseID: exerciseId, variationID: variationId,
                   order: order, reps: reps, weight: weight,
                   type: SetType(rawValue: type) ?? .working, rir: rir,
                   machineID: machineId, loadConvention: loadConvention, templateOrder: templateOrder, partialReps: partialReps)
    }
}

/// One `machines` row (BAK-311). Strictly user-owned; the owning `user_id`
/// never reaches the domain layer (same stance as exercises/variations).
struct MachineRow: Codable {
    let id: UUID
    let exerciseId: UUID
    let name: String
    let archivedAt: Date?
    let notes: String?
    let loadsKg: [Double]?
    let convention: LoadConvention?
    let preferredAt: Date?
    func toModel() -> Machine {
        Machine(id: id, exerciseID: exerciseId, name: name, archivedAt: archivedAt,
                notes: notes ?? "", loadsKg: loadsKg ?? [], convention: convention ?? .total,
                preferredAt: preferredAt)
    }
}

struct SessionReadRow: Codable {
    let id: UUID
    let workoutId: UUID?      // NULL once the template was deleted (BAK-211)
    let workoutName: String?  // name snapshot; NULL on pre-0015 rows
    let startedAt: Date
    let endedAt: Date?
    var countsTowardRotation: Bool? = nil
    let sessionSets: [SessionSetReadRow]?   // embed: session_sets(*)
    func toModel() -> WorkoutSession {
        WorkoutSession(id: id, workoutID: workoutId, workoutName: workoutName,
                       startedAt: startedAt, endedAt: endedAt,
                       sets: (sessionSets ?? []).map { $0.toModel() }.sorted { $0.order < $1.order },
                       countsTowardRotation: countsTowardRotation)
    }
}

// MARK: - Workout / Program reads (hydrated graph)
//
// Decoded from the nested embed
//   programs(*, workouts(*, workout_exercises(*, exercises(*, variations(*)), set_specs(*))))
// One round-trip → full domain graph. Embedded relations come back unordered, so
// each `toModel()` sorts children by their `"order"` column to mirror the mocks.

struct SetSpecRow: Codable {
    let id: UUID
    let reps: Int
    let rir: Int
    let type: String
    let order: Int
    /// Planned weight target in kg; NULL (and a pre-0020 payload omitting the
    /// key entirely) decodes to nil = no target (BAK-235).
    let weight: Double?
    func toModel() -> SetSpec {
        SetSpec(id: id, reps: reps, rir: rir, type: SetType(rawValue: type) ?? .working,
                weight: weight)
    }
}

struct WorkoutExerciseRow: Codable {
    let id: UUID
    let exerciseId: UUID
    let variationId: UUID?
    let supersetGroup: String?
    let tempo: String?                // canonical "E-PB-C-PT" or NULL (no tempo)
    let order: Int
    let exercises: ExerciseRow?       // embed: exercises(*,variations(*)) — to-one parent
    let setSpecs: [SetSpecRow]?        // embed: set_specs(*)

    /// `nil` when the parent exercise embed is missing (FK gap) — the caller drops it.
    func toModel() -> WorkoutExercise? {
        guard let exercise = exercises?.toModel() else { return nil }
        return WorkoutExercise(
            id: id, exercise: exercise, variationID: variationId,
            supersetGroup: supersetGroup,
            tempo: tempo.flatMap(Tempo.init(canonical:)),   // malformed/NULL → nil
            sets: (setSpecs ?? []).sorted { $0.order < $1.order }.map { $0.toModel() })
    }
}

struct WorkoutRow: Codable {
    let id: UUID
    let name: String
    let weekdays: [Int]?
    let order: Int
    let targets: [String]?
    let restSeconds: Int?     // rest_seconds
    let notes: String?        // notes
    let workoutExercises: [WorkoutExerciseRow]?   // embed: workout_exercises(...)
    func toModel() -> Workout {
        Workout(id: id, name: name, weekdays: weekdays ?? [], order: order,
                exercises: (workoutExercises ?? [])
                    .sorted { $0.order < $1.order }
                    .compactMap { $0.toModel() },
                targets: (targets ?? []).map(MuscleGroup.from(catalog:)),
                restSeconds: restSeconds,
                notes: notes ?? "")
    }
}

struct ProgramRow: Codable {
    let id: UUID
    let name: String
    let weeks: Int
    let isActive: Bool
    let workouts: [WorkoutRow]?   // embed: workouts(...)
    func toModel() -> Program {
        Program(id: id, name: name, weeks: weeks, isActive: isActive,
                workouts: (workouts ?? []).sorted { $0.order < $1.order }.map { $0.toModel() })
    }
}
