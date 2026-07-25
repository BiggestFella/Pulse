import Foundation
import Supabase

/// Exercise catalog reads. The catalog is global (RLS: readable by all), so no
/// user scoping. Variations come back via the embedded select.
struct SupabaseExerciseRepository: ExerciseRepository {
    let client: SupabaseClient

    func fetchCatalog() async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await client
            .from("exercises").select("*,variations!variations_exercise_id_fkey(*)").order("name")
            .execute().value
        return rows.map { $0.toModel() }
    }

    func fetchExercises(muscleGroup: String) async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await client
            .from("exercises").select("*,variations!variations_exercise_id_fkey(*)")
            .eq("muscle_group", value: muscleGroup).order("name")
            .execute().value
        return rows.map { $0.toModel() }
    }

    func fetchExercise(id: Exercise.ID) async throws -> Exercise? {
        let rows: [ExerciseRow] = try await client
            .from("exercises").select("*,variations!variations_exercise_id_fkey(*)")
            .eq("id", value: id.uuidString).limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        guard let exercise = try await fetchExercise(id: exerciseID) else { return [] }
        // Exclude the exercise itself server-side instead of downloading the
        // whole muscle group and filtering client-side (BAK-231).
        let rows: [ExerciseRow] = try await client
            .from("exercises").select("*,variations!variations_exercise_id_fkey(*)")
            .eq("muscle_group", value: exercise.muscleGroup)
            .neq("id", value: exerciseID.uuidString)
            .order("name")
            .execute().value
        return rows.map { $0.toModel() }
    }

    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        // Catalog is curated server-side for v1; not written from the app.
        throw RepositoryError.notImplemented
    }

    func archiveExercise(id: Exercise.ID) async throws { throw RepositoryError.notImplemented }
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        throw RepositoryError.notImplemented
    }
    func archiveVariation(id: Variation.ID) async throws { throw RepositoryError.notImplemented }
    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        throw RepositoryError.notImplemented
    }
}
