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

    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        try await inner.alternatives(for: exerciseID)
    }

    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        exerciseSaves += 1
        return try await inner.saveExercise(exercise)
    }

    func archiveExercise(id: Exercise.ID) async throws { try await inner.archiveExercise(id: id) }

    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        if failNextVariationSave {
            failNextVariationSave = false
            throw RepositoryError.forced
        }
        variationSaves += 1
        return try await inner.saveVariation(variation, exerciseID: exerciseID)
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
