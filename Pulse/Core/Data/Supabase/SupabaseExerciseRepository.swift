import Foundation
import Supabase

/// Exercise catalog reads + custom-exercise writes. RLS splits both tables into
/// curated rows (`user_id is null`, visible to everyone) and the signed-in
/// user's own rows, so no query filters on ownership — `select` already returns
/// exactly what the caller may see.
struct SupabaseExerciseRepository: ExerciseRepository {
    let client: SupabaseClient

    /// Variations + the caller's private note in one round-trip. The variation
    /// embed is explicitly ordered: `variations` has no `order` column, so an
    /// unordered embed would drop a newly created variation at an arbitrary
    /// position in the picker's menu.
    private static let graphSelect =
        "*,variations!variations_exercise_id_fkey(*),exercise_notes(text)"

    /// Filters only. `order(...)` returns a `PostgrestTransformBuilder`, which no
    /// longer accepts `eq`/`neq` — so callers add every filter first and order
    /// last, via `ordered(_:)`.
    private func liveQuery() -> PostgrestFilterBuilder {
        client.from("exercises").select(Self.graphSelect)
            .is("archived_at", value: nil)
    }

    private func ordered(_ query: PostgrestFilterBuilder) -> PostgrestTransformBuilder {
        query.order("name").order("name", referencedTable: "variations")
    }

    // MARK: Reads

    func fetchCatalog() async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await ordered(liveQuery()).execute().value
        return rows.map { $0.toModel() }
    }

    func fetchExercises(muscleGroup: String) async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await ordered(
            liveQuery().eq("muscle_group", value: muscleGroup)
        ).execute().value
        return rows.map { $0.toModel() }
    }

    /// No `archived_at` filter: an archived exercise must still resolve for
    /// history and for workouts that already reference it.
    func fetchExercise(id: Exercise.ID) async throws -> Exercise? {
        let rows: [ExerciseRow] = try await client
            .from("exercises").select(Self.graphSelect)
            .eq("id", value: id.uuidString)
            .order("name", referencedTable: "variations")
            .limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        guard let exercise = try await fetchExercise(id: exerciseID) else { return [] }
        let rows: [ExerciseRow] = try await ordered(
            liveQuery()
                .eq("muscle_group", value: exercise.muscleGroup)
                .neq("id", value: exerciseID.uuidString)
        ).execute().value
        return rows.map { $0.toModel() }
    }

    // MARK: Writes

    /// Upserts one owned `exercises` row. `user_id` is stamped from the session
    /// (RLS rejects anything else). Nested variations are NOT diffed here —
    /// `saveVariation` owns those, one explicit statement each.
    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        let userID = try await client.auth.session.user.id
        let row = ExerciseWriteRow(
            id: exercise.id,
            userId: userID,
            name: exercise.name,
            muscleGroup: exercise.muscleGroup,
            defaultVariationId: exercise.defaultVariationID,
            archivedAt: exercise.archivedAt)
        let saved: [ExerciseRow] = try await client
            .from("exercises").upsert(row, onConflict: "id")
            .select(Self.graphSelect)
            .execute().value
        guard let model = saved.first?.toModel() else { throw RepositoryError.notFound }
        return model
    }

    func archiveExercise(id: Exercise.ID) async throws {
        try await client.from("exercises")
            .update(["archived_at": Date().ISO8601Format()])
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Also valid against a curated exercise — the `insert_own_variations`
    /// policy only requires the parent to be one the caller can see.
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        let userID = try await client.auth.session.user.id
        let row = VariationWriteRow(
            id: variation.id,
            exerciseId: exerciseID,
            userId: userID,
            name: variation.name,
            equipment: variation.equipment,
            archivedAt: variation.archivedAt)
        let saved: [VariationRow] = try await client
            .from("variations").upsert(row, onConflict: "id").select("*")
            .execute().value
        guard let model = saved.first?.toModel() else { throw RepositoryError.notFound }
        return model
    }

    func archiveVariation(id: Variation.ID) async throws {
        try await client.from("variations")
            .update(["archived_at": Date().ISO8601Format()])
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Upserts on the composite primary key. Whitespace-only clears the note.
    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        let userID = try await client.auth.session.user.id
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try await client.from("exercise_notes").delete()
                .eq("user_id", value: userID.uuidString)
                .eq("exercise_id", value: exerciseID.uuidString)
                .execute()
            return
        }
        try await client.from("exercise_notes")
            .upsert(ExerciseNoteWriteRow(userId: userID, exerciseId: exerciseID, text: trimmed),
                    onConflict: "user_id,exercise_id")
            .execute()
    }
}
