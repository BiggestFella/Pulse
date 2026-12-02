import Foundation

protocol CoverageRepository {
    func settings() async throws -> CoverageSettings
    func save(_ settings: CoverageSettings) async throws
    func recentResponses() async throws -> [CoverageResponse]
    func record(_ response: CoverageResponse) async throws
}

@MainActor
final class InMemoryCoverageRepository: CoverageRepository {
    private var preferences: CoverageSettings
    private var responses: [CoverageResponse] = []

    init(preferences: CoverageSettings = CoverageSettings()) { self.preferences = preferences }

    func settings() async throws -> CoverageSettings { preferences }
    func save(_ settings: CoverageSettings) async throws { preferences = settings }
    func recentResponses() async throws -> [CoverageResponse] { responses }
    func record(_ response: CoverageResponse) async throws {
        responses.removeAll { $0.id == response.id }
        responses.insert(response, at: 0)
    }
}
