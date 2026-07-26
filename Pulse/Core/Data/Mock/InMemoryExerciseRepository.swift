import Foundation

@MainActor
struct InMemoryExerciseRepository: ExerciseRepository {
    let store: MockStore

    // MARK: Reads

    func fetchCatalog() async throws -> [Exercise] {
        try await store.gate()
        return store.exercises.filter { $0.archivedAt == nil }
    }
    func fetchExercises(muscleGroup: String) async throws -> [Exercise] {
        try await store.gate()
        return store.exercises.filter { $0.muscleGroup == muscleGroup && $0.archivedAt == nil }
    }
    /// Archived rows included on purpose (history / existing workouts).
    func fetchExercise(id: Exercise.ID) async throws -> Exercise? {
        try await store.gate(); return store.exercises.first { $0.id == id }
    }
    /// Archived rows included, same as `fetchExercise(id:)`.
    func fetchExercises(ids: [Exercise.ID]) async throws -> [Exercise] {
        try await store.gate()
        let wanted = Set(ids)
        return store.exercises.filter { wanted.contains($0.id) }
    }
    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        try await store.gate()
        guard let base = store.exercises.first(where: { $0.id == exerciseID }) else { return [] }
        return store.exercises.filter {
            $0.muscleGroup == base.muscleGroup && $0.id != exerciseID && $0.archivedAt == nil
        }
    }

    // MARK: Writes

    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        try await store.gate()
        if let i = store.exercises.firstIndex(where: { $0.id == exercise.id }) {
            // Preserve variations and archivedAt: saveExercise never diffs
            // variations (saveVariation owns those), and archiving is owned
            // exclusively by archiveExercise — an ordinary save must not be
            // able to resurrect an archived row (matches the live repository,
            // whose write row omits archived_at entirely).
            var updated = exercise
            updated.variations = store.exercises[i].variations
            updated.archivedAt = store.exercises[i].archivedAt
            store.exercises[i] = updated
            return updated
        }
        // A fresh insert has no persisted variations yet — matches the live
        // repository, whose returning select can't see rows saveVariation
        // hasn't written.
        var inserted = exercise
        inserted.variations = []
        store.exercises.append(inserted)
        return inserted
    }

    func archiveExercise(id: Exercise.ID) async throws {
        try await store.gate()
        guard let i = store.exercises.firstIndex(where: { $0.id == id }) else {
            throw RepositoryError.notFound
        }
        store.exercises[i].archivedAt = Date()
    }

    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        try await store.gate()
        guard let i = store.exercises.firstIndex(where: { $0.id == exerciseID }) else {
            throw RepositoryError.notFound
        }
        if let j = store.exercises[i].variations.firstIndex(where: { $0.id == variation.id }) {
            store.exercises[i].variations[j] = variation
        } else {
            store.exercises[i].variations.append(variation)
        }
        return variation
    }

    func archiveVariation(id: Variation.ID) async throws {
        try await store.gate()
        for i in store.exercises.indices {
            if let j = store.exercises[i].variations.firstIndex(where: { $0.id == id }) {
                store.exercises[i].variations[j].archivedAt = Date()
                return
            }
        }
        throw RepositoryError.notFound
    }

    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        try await store.gate()
        guard let i = store.exercises.firstIndex(where: { $0.id == exerciseID }) else {
            throw RepositoryError.notFound
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        store.exercises[i].notes = trimmed.isEmpty ? nil : trimmed
    }
}
