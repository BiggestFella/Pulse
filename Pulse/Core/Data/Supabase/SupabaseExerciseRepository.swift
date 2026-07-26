import Foundation
import Supabase

/// Exercise catalog reads + custom-exercise writes. RLS splits both tables into
/// curated rows (`user_id is null`, visible to everyone) and the signed-in
/// user's own rows, so no query filters on ownership — `select` already returns
/// exactly what the caller may see.
struct SupabaseExerciseRepository: ExerciseRepository {
    let client: SupabaseClient

    /// Variations + the caller's private note in one round-trip. Shape only —
    /// see `ordered(_:)` for why (and where) the variation embed gets ordered.
    private static let graphSelect =
        "*,variations!variations_exercise_id_fkey(*),exercise_notes(text)"

    /// Filters only. `order(...)` returns a `PostgrestTransformBuilder`, which
    /// has no `eq`/`neq` — so callers add every filter first and order last,
    /// via `ordered(_:)`.
    private func liveQuery() -> PostgrestFilterBuilder {
        client.from("exercises").select(Self.graphSelect)
            .is("archived_at", value: nil)
    }

    /// Orders the parent list and, since `variations` has no `order` column,
    /// the variation embed too — otherwise a newly created variation would
    /// land at an arbitrary position in the picker's menu.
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

    /// One `in (…)` round-trip, no `archived_at` filter — see the protocol: a
    /// logged set or a PR must keep its exercise's name and muscle group after
    /// the user archives it. The variation embed is ordered for the same reason
    /// every other graph read is; the parent order is irrelevant (callers index
    /// by id), so `ordered(_:)` is deliberately not used.
    func fetchExercises(ids: [Exercise.ID]) async throws -> [Exercise] {
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return [] }
        let rows: [ExerciseRow] = try await client
            .from("exercises").select(Self.graphSelect)
            .in("id", values: unique.map(\.uuidString))
            .order("name", referencedTable: "variations")
            .execute().value
        return rows.map { $0.toModel() }
    }

    /// Everything the caller can see, archived rows included. Not on the
    /// protocol: the only callers are the stats and PR derivations in this
    /// folder, which need an exercise's muscle group and default variation for
    /// every set the user has ever logged — including sets against an exercise
    /// they have since archived. `fetchCatalog()` would silently drop that
    /// volume out of its muscle bucket.
    func fetchAllIncludingArchived() async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await ordered(
            client.from("exercises").select(Self.graphSelect)
        ).execute().value
        return rows.map { $0.toModel() }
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
    /// `saveVariation` owns those, one explicit statement each. The returning
    /// select is ordered like every other graph read: a create round-trips
    /// straight back to the caller, so this is exactly the case the ordering
    /// requirement exists for.
    ///
    /// The returned exercise's `id` may differ from the one passed in: 0022's
    /// BEFORE INSERT trigger mints the id of a row the server has not seen (see
    /// `ExerciseWriteRow`). Callers must adopt what comes back — an insert under
    /// a discarded id, retried, would create a second row.
    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        let userID = try await client.auth.session.user.id
        let row = ExerciseWriteRow(
            id: exercise.id,
            userId: userID,
            name: exercise.name,
            muscleGroup: exercise.muscleGroup,
            defaultVariationId: exercise.defaultVariationID)
        let saved: [ExerciseRow] = try await client
            .from("exercises").upsert(row, onConflict: "id")
            .select(Self.graphSelect)
            .order("name", referencedTable: "variations")
            .execute().value
        guard let model = saved.first?.toModel() else { throw RepositoryError.notFound }
        return model
    }

    /// Throws `.notFound` if no row the caller owns matches `id` — a PATCH
    /// filtered only by `id` that RLS narrows to zero rows (curated exercise,
    /// or another user's) is a 200 with an empty body, not an error, so the
    /// affected-row count has to be checked explicitly.
    func archiveExercise(id: Exercise.ID) async throws {
        let response = try await client.from("exercises")
            .update(ArchiveStamp(archivedAt: Date()), returning: .minimal, count: .exact)
            .eq("id", value: id.uuidString)
            .execute()
        guard (response.count ?? 0) > 0 else { throw RepositoryError.notFound }
    }

    /// Also valid against a curated exercise — the `insert_own_variations`
    /// policy only requires the parent to be one the caller can see.
    ///
    /// Like `saveExercise`, the returned row carries the authoritative `id`:
    /// 0022 mints it server-side on insert. The default-variation write needs a
    /// persisted id (0019's composite FK), so the caller has to adopt this one.
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        let userID = try await client.auth.session.user.id
        let row = VariationWriteRow(
            id: variation.id,
            exerciseId: exerciseID,
            userId: userID,
            name: variation.name,
            equipment: variation.equipment)
        let saved: [VariationRow] = try await client
            .from("variations").upsert(row, onConflict: "id").select("*")
            .execute().value
        guard let model = saved.first?.toModel() else { throw RepositoryError.notFound }
        return model
    }

    /// See `archiveExercise` — same "affected-row count" reasoning applies.
    func archiveVariation(id: Variation.ID) async throws {
        let response = try await client.from("variations")
            .update(ArchiveStamp(archivedAt: Date()), returning: .minimal, count: .exact)
            .eq("id", value: id.uuidString)
            .execute()
        guard (response.count ?? 0) > 0 else { throw RepositoryError.notFound }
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
            .upsert(ExerciseNoteWriteRow(userId: userID, exerciseId: exerciseID,
                                          text: trimmed, updatedAt: Date()),
                    onConflict: "user_id,exercise_id")
            .execute()
    }
}
