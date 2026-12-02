import Foundation
import Supabase

/// Persists a finished session to Supabase: one `sessions` row (stamped with the
/// signed-in user) + its `session_sets` (each carrying the variation logged).
/// Uses the shared signed-in client so RLS sees `auth.uid()`.
struct SupabaseSessionWriter: SessionWriter {
    let client: SupabaseClient
    var setupCache: WorkoutSetupCache?

    // Encoded with the client's convertToSnakeCase encoder → snake_case columns.
    private struct SessionRow: Encodable {
        let id: UUID
        let userId: UUID
        let workoutId: UUID?      // nullable since BAK-211 (history outlives templates)
        let workoutName: String?  // name snapshot written at save time (BAK-211)
        let startedAt: Date
        let endedAt: Date?
        let countsTowardRotation: Bool?
    }
    func save(_ session: WorkoutSession) async throws {
        let userID = try await client.auth.session.user.id
        try BufferedSessionAccount.validate(userID)

        // Upsert (not insert) so replaying a buffered session that partially wrote —
        // e.g. the `sessions` row committed but `session_sets` then failed — completes
        // idempotently instead of colliding on the primary key (BAK-67). Conflict
        // resolution defaults to the PK (`id`).
        try await client.from("sessions").upsert(SessionRow(
            id: session.id, userId: userID, workoutId: session.workoutID,
            workoutName: session.workoutName,
            startedAt: session.startedAt, endedAt: session.endedAt,
            countsTowardRotation: session.countsTowardRotation)).execute()

        // Shared write DTO (BAK-231); its explicit-null encoding also keeps every
        // object in the bulk upsert carrying the same keys (mixed key sets are
        // rejected by the PostgREST bulk endpoint).
        let rows = session.sets.map { SessionSetWriteRow(set: $0, sessionID: session.id) }
        if !rows.isEmpty {
            // A lost acknowledgement may leave the original finish buffered after a
            // lifter corrects a persisted set. Only insert children still missing.
            try await client.from("session_sets")
                .upsert(rows, onConflict: "id", ignoreDuplicates: true).execute()
            for exercise in Set(session.sets.map(\.exerciseID)) {
                await setupCache?.invalidate("target.\(exercise.uuidString).", for: userID)
            }
        }
    }
}
