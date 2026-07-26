import Foundation

/// The exercise catalog and its variations. Curated rows (`isCustom == false`)
/// are read-only; the write methods only ever succeed against the signed-in
/// user's own rows, except `saveVariation` and `saveNotes`, which may also
/// attach to a curated exercise.
protocol ExerciseRepository {
    /// Pick lists: excludes archived exercises.
    func fetchCatalog() async throws -> [Exercise]
    func fetchExercises(muscleGroup: String) async throws -> [Exercise]
    /// Deliberately returns archived exercises too, so history and workouts that
    /// already reference one still resolve it.
    func fetchExercise(id: Exercise.ID) async throws -> Exercise?
    /// The batched form of `fetchExercise(id:)`, archived rows included — one
    /// round-trip for a whole screen's worth of ids.
    ///
    /// Read models that only need to *name* an exercise must use this rather than
    /// `fetchCatalog()`: archiving is the only delete this feature has, there is
    /// no unarchive, and a name resolved from the pick-list catalog turns every
    /// past session and PR for an archived exercise into "Exercise" permanently
    /// (spec decision 4: logged sets, PRs and stats stay intact and correct).
    /// Order is unspecified — callers index by id.
    func fetchExercises(ids: [Exercise.ID]) async throws -> [Exercise]
    /// Same-muscle-group alternatives for the swap sheet (excludes `exerciseID`
    /// and archived exercises).
    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise]

    /// Insert or update ONE owned exercise row (name, muscle group, default
    /// variation). Does not diff nested variations — use `saveVariation`. Never
    /// touches `archivedAt` — archiving is owned exclusively by
    /// `archiveExercise`. The returned exercise's `variations` reflect only
    /// what is already persisted (empty on a fresh insert, since no
    /// `saveVariation` call has happened yet) — never the caller's in-memory
    /// `exercise.variations`.
    func saveExercise(_ exercise: Exercise) async throws -> Exercise
    /// Throws `.notFound` if no row the caller owns matches `id` (unknown id,
    /// a curated row, or another user's row).
    func archiveExercise(id: Exercise.ID) async throws
    /// Valid against a curated exercise: that is how a user adds their own
    /// variation to a catalog movement. Never touches `archivedAt` — see
    /// `archiveVariation`.
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation
    /// Throws `.notFound` if no row the caller owns matches `id` (unknown id,
    /// or another user's row).
    func archiveVariation(id: Variation.ID) async throws
    /// Upserts the caller's private note. Whitespace-only text clears it.
    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws
}
