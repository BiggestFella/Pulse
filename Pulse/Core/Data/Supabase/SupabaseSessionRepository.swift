import Foundation
import Supabase

/// Logged sessions + their sets. The active flow persists a finished session in
/// one shot via `SupabaseSessionWriter`; these granular methods back History,
/// Exercise Detail, and any incremental logging. RLS scopes rows to the user;
/// inserts stamp `user_id` from the signed-in session.
struct SupabaseSessionRepository: SessionRepository {
    let client: SupabaseClient
    var setupCache: WorkoutSetupCache?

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
        let user = client.auth.currentUser?.id
        try await client.from("session_sets")
            .insert(SessionSetWriteRow(set: set, sessionID: sessionID)).execute()
        await setupCache?.invalidate("target.\(set.exerciseID.uuidString).", for: user)
    }

    /// A correction only changes the fields the lifter can edit. Explicit nulls
    /// clear an old variation, machine, or partial count on the same result.
    private struct SetCorrection: Encodable {
        let set: SessionSet
        enum CodingKeys: String, CodingKey { case exerciseId, variationId, machineId, loadConvention, reps, weight, partialReps }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(set.exerciseID, forKey: .exerciseId)
            try values.encode(set.variationID, forKey: .variationId)
            try values.encode(set.machineID, forKey: .machineId)
            try values.encode(set.loadConvention ?? .total, forKey: .loadConvention)
            try values.encode(set.reps, forKey: .reps)
            try values.encode(set.weight, forKey: .weight)
            try values.encode(set.partialReps, forKey: .partialReps)
        }
    }

    func correctSet(_ set: SessionSet, in sessionID: WorkoutSession.ID) async throws {
        let user = client.auth.currentUser?.id
        let updated: [SessionIDRow] = try await client.from("session_sets")
            .update(SetCorrection(set: set))
            .eq("id", value: set.id.uuidString).eq("session_id", value: sessionID.uuidString)
            .select("id").execute().value
        guard updated.count == 1 else { throw RepositoryError.notFound }
        await setupCache?.invalidate("target.", for: user)
    }

    func finishSession(id: WorkoutSession.ID, endedAt: Date) async throws -> WorkoutSession {
        try await client.from("sessions")
            .update(EndedUpdate(endedAt: endedAt)).eq("id", value: id.uuidString).execute()
        guard let session = try await fetchSession(id: id) else { throw RepositoryError.notFound }
        return session
    }

    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws {
        let user = client.auth.currentUser?.id
        let result = try await client.from("session_sets")
            .update(["machine_id": machine.id.uuidString, "load_convention": machine.convention.rawValue],
                    returning: .minimal, count: .exact)
            .eq("id", value: setID.uuidString).eq("session_id", value: sessionID.uuidString)
            .eq("exercise_id", value: exerciseID.uuidString).is("machine_id", value: nil)
            .execute()
        guard result.count == 1 else { throw RepositoryError.notFound }
        await setupCache?.invalidate("target.\(exerciseID.uuidString).", for: user)
    }

    /// Filter the embedded sets before limiting sessions. A rarely used backup
    /// can have a valid baseline older than the exercise history sheet's window.
    func latestWorkingGroup(for setup: WorkoutSetup) async throws -> HistoricSetGroup? {
        if let setupCache {
            // Cache the dated evidence; an empty array is a verified first use.
            let groups: [HistoricSetGroup] = try await setupCache.read(setup.cacheKey) {
                try await fetchLatestWorkingGroup(for: setup).map { [$0] } ?? []
            }
            return groups.first
        }
        return try await fetchLatestWorkingGroup(for: setup)
    }

    private func fetchLatestWorkingGroup(for setup: WorkoutSetup) async throws -> HistoricSetGroup? {
        var query = client.from("sessions").select("*,session_sets!inner(*)")
            .not("ended_at", operator: .is, value: AnyJSON.null)
            .eq("session_sets.exercise_id", value: setup.exerciseID.uuidString)
            .eq("session_sets.type", value: SetType.working.rawValue)
            .eq("session_sets.load_convention", value: setup.convention.rawValue)
        if let id = setup.variationID { query = query.eq("session_sets.variation_id", value: id.uuidString) }
        else { query = query.is("session_sets.variation_id", value: nil) }
        if let id = setup.machineID { query = query.eq("session_sets.machine_id", value: id.uuidString) }
        else { query = query.is("session_sets.machine_id", value: nil) }
        let rows: [SessionReadRow] = try await query.order("started_at", ascending: false)
            .order("id", ascending: false).limit(1).execute().value
        return rows.first.map {
            HistoricSetGroup(id: $0.id, date: $0.startedAt, sets: $0.toModel().sets)
        }
    }

    func deleteSession(id: WorkoutSession.ID) async throws {
        let user = client.auth.currentUser?.id
        try await client.from("sessions").delete().eq("id", value: id.uuidString).execute()
        await setupCache?.invalidate("target.", for: user)
    }

    // MARK: Reads

    func fetchSessions(limit: Int?) async throws -> [WorkoutSession] {
        // The API caps a single response. A cycle and last-trained dates can
        // depend on older sessions, even when several years of logs exist.
        let pageSize = 250
        var sessions: [WorkoutSession] = []
        while limit.map({ sessions.count < $0 }) ?? true {
            let count = min(pageSize, limit.map { $0 - sessions.count } ?? pageSize)
            let rows: [SessionReadRow] = try await client.from("sessions")
                .select("*,session_sets(*)")
                .order("started_at", ascending: false).order("id", ascending: false)
                .range(from: sessions.count, to: sessions.count + count - 1).execute().value
            sessions.append(contentsOf: rows.map { $0.toModel() })
            if rows.count < count { break }
        }
        return sessions
    }

    func fetchSession(id: WorkoutSession.ID) async throws -> WorkoutSession? {
        let rows: [SessionReadRow] = try await client
            .from("sessions").select("*,session_sets(*)").eq("id", value: id.uuidString).limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func fetchSession(containingSet id: SessionSet.ID) async throws -> WorkoutSession? {
        struct Parent: Decodable { let sessionId: UUID }
        // A pre-UUID active snapshot still has the immutable result IDs. Resolve
        // one PK under owner RLS, then hydrate only its single parent receipt.
        let rows: [Parent] = try await client.from("session_sets").select("session_id")
            .eq("id", value: id).limit(1).execute().value
        guard let parent = rows.first else { return nil }
        return try await fetchSession(id: parent.sessionId)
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
