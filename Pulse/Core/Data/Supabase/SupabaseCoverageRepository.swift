import Foundation
import Supabase

struct SupabaseCoverageRepository: CoverageRepository {
    let client: SupabaseClient
    private struct PreferenceRow: Codable { var userId: UUID; var settings: CoverageSettings }
    private struct ResponseRow: Codable {
        var id: UUID
        var userId: UUID
        var recordedAt: Date
        var response: CoverageResponse
    }

    func settings() async throws -> CoverageSettings {
        let rows: [PreferenceRow] = try await client.from("muscle_coverage_preferences")
            .select().limit(1).execute().value
        return rows.first?.settings ?? CoverageSettings()
    }

    func save(_ settings: CoverageSettings) async throws {
        let user = try await client.auth.session.user.id
        try await client.from("muscle_coverage_preferences").upsert(
            PreferenceRow(userId: user, settings: settings), onConflict: "user_id").execute()
    }

    func recentResponses() async throws -> [CoverageResponse] {
        let rows: [ResponseRow] = try await client.from("muscle_coverage_responses")
            .select().order("recorded_at", ascending: false).limit(100).execute().value
        return rows.map(\.response)
    }

    func record(_ response: CoverageResponse) async throws {
        let user = try await client.auth.session.user.id
        try await client.from("muscle_coverage_responses").upsert(ResponseRow(id: response.id, userId: user,
            recordedAt: response.date, response: response), onConflict: "id").execute()
    }
}
