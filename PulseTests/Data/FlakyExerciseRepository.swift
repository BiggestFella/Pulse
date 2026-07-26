import Foundation
@testable import Pulse

/// Wraps `InMemoryExerciseRepository` so one chosen step of a multi-write save
/// can be made to fail, leaving the write partially applied the way a dropped
/// connection would. `MockStore.forceError` can only fail *every* call, so it
/// cannot produce that state.
///
/// Each `failNext…` flag fires once and clears itself, so the retry succeeds.
/// The counters exist so a test can assert a write did *not* happen.
@MainActor
final class FlakyExerciseRepository: ExerciseRepository {
    private let inner: InMemoryExerciseRepository

    var failNextVariationSave = false
    var failNextVariationArchive = false
    var failNextNotesSave = false

    /// Fail the Nth `saveExercise` call of this repository's lifetime (1-based).
    /// The other flags fire once and clear; this one is an ordinal because a
    /// single `save()` calls `saveExercise` twice — call 1 is the exercise row,
    /// call 2 the default-variation write — and the two failures land the
    /// sequence in different states.
    var failExerciseSaveOnAttempt: Int?
    private(set) var exerciseSaveAttempts = 0

    /// Mirrors `0022_custom_exercises.sql`: the server mints the id of a
    /// user-owned catalog row it has not seen before, so a client-chosen id is
    /// only a suggestion. The in-memory repository honours whatever id it is
    /// handed, which would let the editor's retry logic look correct while
    /// silently depending on client-minted ids that production discards.
    ///
    /// An id that already identifies a stored row is kept, exactly as the
    /// trigger does — otherwise every upsert would fork the row it means to
    /// update.
    var mintsServerIDs = false

    private(set) var exerciseSaves = 0
    private(set) var variationSaves = 0
    private(set) var variationArchives = 0
    private(set) var noteSaves = 0

    init(inner: InMemoryExerciseRepository) { self.inner = inner }

    func fetchCatalog() async throws -> [Exercise] { try await inner.fetchCatalog() }

    func fetchExercises(muscleGroup: String) async throws -> [Exercise] {
        try await inner.fetchExercises(muscleGroup: muscleGroup)
    }

    func fetchExercise(id: Exercise.ID) async throws -> Exercise? {
        try await inner.fetchExercise(id: id)
    }

    func fetchExercises(ids: [Exercise.ID]) async throws -> [Exercise] {
        try await inner.fetchExercises(ids: ids)
    }

    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        try await inner.alternatives(for: exerciseID)
    }

    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        exerciseSaveAttempts += 1
        if failExerciseSaveOnAttempt == exerciseSaveAttempts { throw RepositoryError.forced }
        exerciseSaves += 1
        var row = exercise
        if mintsServerIDs, !storedExerciseIDs.contains(exercise.id) { row.id = UUID() }
        return try await inner.saveExercise(row)
    }

    private var storedExerciseIDs: Set<Exercise.ID> {
        Set(inner.store.exercises.map(\.id))
    }

    private var storedVariationIDs: Set<Variation.ID> {
        Set(inner.store.exercises.flatMap { $0.variations }.map(\.id))
    }

    func archiveExercise(id: Exercise.ID) async throws { try await inner.archiveExercise(id: id) }

    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        if failNextVariationSave {
            failNextVariationSave = false
            throw RepositoryError.forced
        }
        variationSaves += 1
        var row = variation
        if mintsServerIDs, !storedVariationIDs.contains(variation.id) { row.id = UUID() }
        return try await inner.saveVariation(row, exerciseID: exerciseID)
    }

    func archiveVariation(id: Variation.ID) async throws {
        if failNextVariationArchive {
            failNextVariationArchive = false
            throw RepositoryError.forced
        }
        variationArchives += 1
        try await inner.archiveVariation(id: id)
    }

    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        if failNextNotesSave {
            failNextNotesSave = false
            throw RepositoryError.forced
        }
        noteSaves += 1
        try await inner.saveNotes(text, for: exerciseID)
    }
}
