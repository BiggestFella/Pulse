import Foundation

struct PositionAdvice {
    var next: Variation
    var previous: Variation
    var last: PositionPerformance

    @MainActor
    static func forSlot(exercise: Exercise, planned: UUID?, repository: any PositionRepository) async throws -> Self? {
        let owner = repository.accountID
        guard let planned, let pair = try await repository.pair(for: exercise.id), pair.other(than: planned) != nil else { return nil }
        guard repository.accountID == owner else { throw RepositoryError.notFound }
        let available = exercise.variations.filter { $0.archivedAt == nil }
        guard let last = try await repository.lastPerformance(for: exercise.id, pair: pair),
              let nextID = pair.other(than: last.variationId),
              let previous = available.first(where: { $0.id == last.variationId }),
              let next = available.first(where: { $0.id == nextID }) else { return nil }
        guard repository.accountID == owner else { throw RepositoryError.notFound }
        return Self(next: next, previous: previous, last: last)
    }
}
