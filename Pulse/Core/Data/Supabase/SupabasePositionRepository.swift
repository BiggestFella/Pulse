import Foundation
import Supabase

@MainActor
struct SupabasePositionRepository: PositionRepository {
    let client: SupabaseClient
    let cache: OfflineReadCache

    private struct PairRow: Codable {
        var userId: UUID
        var exerciseId: UUID
        var firstId: UUID
        var secondId: UUID
    }

    func pair(for exercise: UUID) async throws -> PositionPair? {
        let rows: [PairRow] = try await client.from("position_pairs").select()
            .eq("exercise_id", value: exercise).limit(1).execute().value
        return rows.first.map { PositionPair(first: $0.firstId, second: $0.secondId) }
    }

    func save(pair: PositionPair?, for exercise: UUID) async throws {
        guard let userID = client.auth.currentUser?.id else { throw RepositoryError.notFound }
        if let pair {
            try await client.from("position_pairs").upsert(PairRow(userId: userID, exerciseId: exercise,
                firstId: pair.first, secondId: pair.second), onConflict: "user_id,exercise_id").execute()
        } else {
            try await client.from("position_pairs").delete().eq("user_id", value: userID)
                .eq("exercise_id", value: exercise).execute()
        }
    }

    func lastPerformance(for exercise: UUID, pair: PositionPair) async throws -> PositionPerformance? {
        let rows: [PositionPerformance] = try await client.rpc("last_position_performance", params: [
            "exercise": exercise, "first_position": pair.first, "second_position": pair.second
        ]).execute().value
        return rows.first
    }

    func makeUsual(_ selection: ExerciseSelection, slot: UUID, workout: UUID) async throws {
        guard let owner = client.auth.currentUser?.id else { throw RepositoryError.notFound }
        let change: [String: AnyJSON] = [
            "workout": .string(workout.uuidString), "slot": .string(slot.uuidString),
            "exercise": .string(selection.exercise.id.uuidString),
            "variation": selection.variationID.map { .string($0.uuidString) } ?? .null
        ]
        try await client.rpc("set_usual_workout_position", params: change).execute()
        guard client.auth.currentUser?.id == owner else { throw RepositoryError.notFound }
        cache.remove(prefix: "workouts.")
        cache.remove(prefix: "programs.")
    }
}
