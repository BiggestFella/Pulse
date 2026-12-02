import Foundation
import Supabase

/// Logged sessions + their sets. The active flow persists a finished session in
/// one shot via `SupabaseSessionWriter`; these granular methods back History,
/// Exercise Detail, and any incremental logging. RLS scopes rows to the user;
/// inserts stamp `user_id` from the signed-in session.
struct SupabaseSessionRepository: SessionRepository {
    let client: SupabaseClient

    private struct SessionInsertRow: Encodable {
        let id: UUID
        let userId: UUID
        let workoutId: UUID
        let workoutName: String?  // name snapshot; survives template deletion (BAK-211)
        let startedAt: Date
    }
    private struct EndedUpdate: Encodable { let endedAt: Date }

    // MARK: Writes

    func startSession(workoutID: Workout.ID, workoutName: String?, at: Date) async throws -> WorkoutSession {
        let userID = try await client.auth.session.user.id
        let session = WorkoutSession(workoutID: workoutID, workoutName: workoutName,
                                     startedAt: at, endedAt: nil, sets: [])
        try await client.from("sessions").insert(SessionInsertRow(
            id: session.id, userId: userID, workoutId: workoutID,
            workoutName: workoutName, startedAt: at)).execute()
        return session
    }

    func appendSet(_ set: SessionSet, to sessionID: WorkoutSession.ID) async throws {
        try await client.from("session_sets")
            .insert(SessionSetWriteRow(set: set, sessionID: sessionID)).execute()
    }

    /// A correction only changes the fields the lifter can edit. Explicit nulls
    /// clear an old variation, machine, or partial count on the same result.
    private struct SetCorrection: Encodable {
        let set: SessionSet
        enum CodingKeys: String, CodingKey { case exerciseId, variationId, machineId, reps, weight, partialReps }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(set.exerciseID, forKey: .exerciseId)
            try values.encode(set.variationID, forKey: .variationId)
            try values.encode(set.machineID, forKey: .machineId)
            try values.encode(set.reps, forKey: .reps)
            try values.encode(set.weight, forKey: .weight)
            try values.encode(set.partialReps, forKey: .partialReps)
        }
    }

    func correctSet(_ set: SessionSet, in sessionID: WorkoutSession.ID) async throws {
        let updated: [SessionIDRow] = try await client.from("session_sets")
            .update(SetCorrection(set: set))
            .eq("id", value: set.id.uuidString).eq("session_id", value: sessionID.uuidString)
            .select("id").execute().value
        guard updated.count == 1 else { throw RepositoryError.notFound }
    }

    func finishSession(id: WorkoutSession.ID, endedAt: Date) async throws -> WorkoutSession {
        try await client.from("sessions")
            .update(EndedUpdate(endedAt: endedAt)).eq("id", value: id.uuidString).execute()
        guard let session = try await fetchSession(id: id) else { throw RepositoryError.notFound }
        return session
    }

    func deleteSession(id: WorkoutSession.ID) async throws {
        try await client.from("sessions").delete().eq("id", value: id.uuidString).execute()
    }

    // MARK: Reads

    func fetchSessions(limit: Int?) async throws -> [WorkoutSession] {
        let base = client.from("sessions")
            .select("*,session_sets(*)").order("started_at", ascending: false)
        let rows: [SessionReadRow] = try await (limit.map { base.limit($0) } ?? base).execute().value
        return rows.map { $0.toModel() }
    }

    func fetchSession(id: WorkoutSession.ID) async throws -> WorkoutSession? {
        let rows: [SessionReadRow] = try await client
            .from("sessions").select("*,session_sets(*)").eq("id", value: id.uuidString).limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    private struct SessionIDRow: Decodable { let id: UUID }

    func lastSessions(forExercise: Exercise.ID, limit: Int) async throws -> [WorkoutSession] {
        // Push the exercise filter server-side instead of pulling the user's
        // entire history to show a handful of rows (BAK-213). Two bounded
        // round-trips: (1) the ids of the most recent sessions containing the
        // exercise (light select, `!inner` embed filter), then (2) those full
        // sessions — full set lists preserved, mirroring the in-memory repo.
        let idRows: [SessionIDRow] = try await client
            .from("sessions")
            .select("id,session_sets!inner(exercise_id)")
            .eq("session_sets.exercise_id", value: forExercise.uuidString)
            .order("started_at", ascending: false)
            .limit(limit)
            .execute().value
        guard !idRows.isEmpty else { return [] }
        let rows: [SessionReadRow] = try await client
            .from("sessions").select("*,session_sets(*)")
            .in("id", values: idRows.map(\.id.uuidString))
            .order("started_at", ascending: false)
            .execute().value
        return rows.map { $0.toModel() }
    }
}
