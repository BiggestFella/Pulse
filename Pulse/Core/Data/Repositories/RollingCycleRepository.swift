import Foundation
import Supabase

protocol RollingCycleRepository {
    func load() async throws -> RollingCycle?
    func save(_ cycle: RollingCycle?) async throws
}

@MainActor
final class InMemoryRollingCycleRepository: RollingCycleRepository {
    var cycle: RollingCycle?
    func load() async throws -> RollingCycle? { cycle }
    func save(_ cycle: RollingCycle?) async throws { self.cycle = cycle }
}

struct SupabaseRollingCycleRepository: RollingCycleRepository {
    let client: SupabaseClient

    private struct Row: Codable {
        let userId: UUID
        let workoutIds: [UUID]
        let restWeekdays: [Int]
        let startedAt: Date
    }

    func load() async throws -> RollingCycle? {
        let rows: [Row] = try await client.from("rolling_cycles").select().limit(1).execute().value
        return rows.first.map {
            RollingCycle(workoutIDs: $0.workoutIds, restWeekdays: Set($0.restWeekdays), startedAt: $0.startedAt)
        }
    }

    func save(_ cycle: RollingCycle?) async throws {
        guard let id = client.auth.currentUser?.id else { throw RepositoryError.notFound }
        if let cycle {
            try await client.from("rolling_cycles").upsert(Row(userId: id, workoutIds: cycle.workoutIDs,
                restWeekdays: cycle.restWeekdays.sorted(), startedAt: cycle.startedAt), onConflict: "user_id").execute()
        } else {
            try await client.from("rolling_cycles").delete().eq("user_id", value: id).execute()
        }
    }
}
