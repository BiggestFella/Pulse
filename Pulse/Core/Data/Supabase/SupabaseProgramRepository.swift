import Foundation
import Supabase

/// Programs (named multi-week plans of workouts). Reads hydrate the full graph in
/// one round-trip via nested embeds; `saveProgram` upserts workouts in place and
/// replaces only their exercise/set children.
/// User scoping is enforced by RLS once the dev user is signed in.
struct SupabaseProgramRepository: ProgramRepository {
    let client: SupabaseClient

    private struct WorkoutIDRow: Decodable { let id: UUID }

    /// programs → workouts → workout_exercises → (parent exercise + variations) + set_specs.
    static let graphSelect =
        "*,workouts(*,workout_exercises(*,exercises(*,variations!variations_exercise_id_fkey(*),exercise_notes(text)),set_specs(*)))"

    func fetchPrograms() async throws -> [Program] {
        let rows: [ProgramRow] = try await client
            .from("programs").select(Self.graphSelect).order("created_at")
            .execute().value
        return rows.map { $0.toModel() }
    }

    func fetchProgram(id: Program.ID) async throws -> Program? {
        let rows: [ProgramRow] = try await client
            .from("programs").select(Self.graphSelect).eq("id", value: id.uuidString).limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func activeProgram() async throws -> Program? {
        let rows: [ProgramRow] = try await client
            .from("programs").select(Self.graphSelect).eq("is_active", value: true).limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func saveProgram(_ program: Program) async throws -> Program {
        let userID = try await client.auth.session.user.id
        try await client.from("programs").upsert(ProgramWriteRow(
            id: program.id, userId: userID, name: program.name,
            weeks: program.weeks, isActive: program.isActive)).execute()

        // Upsert each workout row IN PLACE and replace only its children — the old
        // delete-everything-then-reinsert hard-failed on `sessions.workout_id`'s
        // RESTRICT once a session was logged, left the program half-written if the
        // reinsert died, and silently reset folder_id (not carried by
        // WorkoutWriteRow) + wiped plan_entries via `on delete set null` (BAK-182;
        // same class of bug as BAK-60 on saveWorkout). Only workouts actually
        // removed from the program are deleted.
        let existing: [WorkoutIDRow] = try await client
            .from("workouts").select("id").eq("program_id", value: program.id.uuidString)
            .execute().value
        let keptIDs = Set(program.workouts.map(\.id))
        let removedIDs = existing.map(\.id).filter { !keptIDs.contains($0) }
        if !removedIDs.isEmpty {
            try await client.from("workouts")
                .delete().in("id", values: removedIDs.map(\.uuidString)).execute()
        }

        let writer = WorkoutGraphWriter(client: client)
        for workout in program.workouts {
            try await client.from("workouts").upsert(WorkoutWriteRow(
                id: workout.id, programId: program.id, name: workout.name,
                weekdays: workout.weekdays, order: workout.order,
                targets: workout.targets.map(\.rawValue),
                restSeconds: workout.restSeconds, notes: workout.notes)).execute()
            try await client.from("workout_exercises")
                .delete().eq("workout_id", value: workout.id.uuidString).execute()
            try await writer.insertChildren(of: workout)
        }

        return try await fetchProgram(id: program.id) ?? program
    }

    func deleteProgram(id: Program.ID) async throws {
        try await client.from("programs").delete().eq("id", value: id.uuidString).execute()
    }

    private struct ActiveFlag: Encodable {
        let isActive: Bool
        enum CodingKeys: String, CodingKey { case isActive = "is_active" }
    }

    func setActiveProgram(id: Program.ID) async throws {
        // Two targeted `is_active` flips — no workout-graph rewrite. RLS scopes
        // both to the user. Activate the target FIRST, then deactivate the rest:
        // if the second write fails (or the app dies between them), the worst
        // case is briefly two active programs — which `activeProgram()`'s
        // `.limit(1)` tolerates — never zero, which silently reparented later
        // standalone workouts to an arbitrary program via
        // `targetProgramID()`'s created_at fallback (BAK-221).
        try await client.from("programs")
            .update(ActiveFlag(isActive: true)).eq("id", value: id.uuidString).execute()
        try await client.from("programs")
            .update(ActiveFlag(isActive: false)).neq("id", value: id.uuidString).execute()
    }
}
