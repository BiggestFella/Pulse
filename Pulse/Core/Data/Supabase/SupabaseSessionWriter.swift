import Foundation
import Supabase

/// Persists a finished session to Supabase: one `sessions` row (stamped with the
/// signed-in user) + its `session_sets` (each carrying the variation logged).
/// Uses the shared signed-in client so RLS sees `auth.uid()`.
struct SupabaseSessionWriter: SessionWriter {
    let client: SupabaseClient

    // Encoded with the client's convertToSnakeCase encoder → snake_case columns.
    private struct SessionRow: Encodable {
        let id: UUID
        let userId: UUID
        let workoutId: UUID
        let startedAt: Date
        let endedAt: Date?
    }
    private struct SetRow: Encodable {
        let id: UUID
        let sessionId: UUID
        let exerciseId: UUID
        let variationId: UUID?
        let reps: Int
        let weight: Double
        let type: String
        let order: Int
        let rir: Int?    // Reps In Reserve; nil → SQL NULL (migration 0006)
    }

    func save(_ session: WorkoutSession) async throws {
        let userID = try await client.auth.session.user.id

        // Upsert (not insert) so replaying a buffered session that partially wrote —
        // e.g. the `sessions` row committed but `session_sets` then failed — completes
        // idempotently instead of colliding on the primary key (BAK-67). Conflict
        // resolution defaults to the PK (`id`).
        try await client.from("sessions").upsert(SessionRow(
            id: session.id, userId: userID, workoutId: session.workoutID,
            startedAt: session.startedAt, endedAt: session.endedAt)).execute()

        let rows = session.sets.map { s in
            SetRow(id: s.id, sessionId: session.id, exerciseId: s.exerciseID,
                   variationId: s.variationID, reps: s.reps, weight: s.weight,
                   type: s.type.rawValue, order: s.order, rir: s.rir)
        }
        if !rows.isEmpty {
            // Upsert for the same idempotent-replay reason (BAK-67): a re-flushed
            // session re-writes its sets by `id` rather than duplicating them.
            try await client.from("session_sets").upsert(rows).execute()
        }
    }
}
