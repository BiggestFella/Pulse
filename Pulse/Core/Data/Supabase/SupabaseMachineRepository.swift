import Foundation
import Supabase

/// Machines against the `machines` table (BAK-311). Strictly user-owned rows —
/// RLS scopes every read/write to the signed-in user, so no `user_id` filter is
/// needed on reads. Uses the shared signed-in client so RLS sees `auth.uid()`.
struct SupabaseMachineRepository: MachineRepository {
    let client: SupabaseClient
    var setupCache: WorkoutSetupCache?

    func machines(forExercise exerciseID: Exercise.ID) async throws -> [Machine] {
        if let setupCache {
            return try await setupCache.read("machines.\(exerciseID.uuidString)") {
                try await fetchMachines(forExercise: exerciseID)
            }
        }
        return try await fetchMachines(forExercise: exerciseID)
    }

    private func fetchMachines(forExercise exerciseID: Exercise.ID) async throws -> [Machine] {
        let rows: [MachineRow] = try await client.from("machines")
            .select()
            .eq("exercise_id", value: exerciseID.uuidString)
            .order("created_at", ascending: true)
            .order("id", ascending: true)
            .execute().value
        return rows.map { $0.toModel() }
    }

    /// Upsert so a lost-ack retry re-writes the same row by `id` instead of
    /// duplicating it (the BAK-67 stance; machine ids are client-minted — no
    /// curated id-space exists to squat, see migration 0023's header).
    func saveMachine(_ machine: Machine) async throws -> Machine {
        let userID = try await client.auth.session.user.id
        let saved: [MachineRow] = try await client
            .from("machines")
            .upsert(MachineWriteRow(machine: machine, userID: userID), onConflict: "id")
            .select()
            .execute().value
        guard let model = saved.first?.toModel() else { throw RepositoryError.notFound }
        await setupCache?.updateMachine(model, for: userID)
        return model
    }

    func prefer(_ id: Machine.ID, for exerciseID: Exercise.ID) async throws {
        let user = client.auth.currentUser?.id
        try await client.rpc("prefer_machine", params: [
            "machine": id.uuidString, "exercise": exerciseID.uuidString
        ]).execute()
        await setupCache?.invalidate("machines.\(exerciseID.uuidString)", for: user)
    }

    /// See `SupabaseExerciseRepository.archiveExercise` — a PATCH that RLS
    /// narrows to zero rows is a 200, so the affected-row count is checked.
    func archiveMachine(id: Machine.ID) async throws {
        let user = client.auth.currentUser?.id
        let response = try await client.from("machines")
            .update(ArchiveStamp(archivedAt: Date()), returning: .minimal, count: .exact)
            .eq("id", value: id.uuidString)
            .execute()
        guard (response.count ?? 0) > 0 else { throw RepositoryError.notFound }
        await setupCache?.invalidate("machines.", for: user)
    }
}
