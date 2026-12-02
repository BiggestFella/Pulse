import Foundation

/// Cache only confirmed pair settings and confirmed last-performance receipts.
/// Reconcile the current account’s pending sessions anew on every read.
@MainActor
struct BufferedPositionRepository: PositionRepository {
    let remote: any PositionRepository
    let cache: WorkoutSetupCache
    let history: PendingWorkoutHistory
    var accountID: UUID? { cache.account() }

    func pair(for exercise: UUID) async throws -> PositionPair? {
        let pairs: [PositionPair] = try await cache.read("position-pair.\(exercise)") {
            try await remote.pair(for: exercise).map { [$0] } ?? []
        }
        return pairs.first
    }

    func save(pair: PositionPair?, for exercise: UUID) async throws {
        guard let user = cache.account() else { throw RepositoryError.notFound }
        try await remote.save(pair: pair, for: exercise)
        try cache.storeConfirmed(pair.map { [$0] } ?? [], key: "position-pair.\(exercise)", for: user)
    }

    func lastPerformance(for exercise: UUID, pair: PositionPair) async throws -> PositionPerformance? {
        try await history.lastPosition(exercise: exercise, pair: pair) {
            let key = "target.\(exercise).position.\(pair.first).\(pair.second)"
            let rows: [PositionPerformance] = try await cache.read(key) {
                try await remote.lastPerformance(for: exercise, pair: pair).map { [$0] } ?? []
            }
            return rows.first
        }
    }

    func makeUsual(_ selection: ExerciseSelection, slot: UUID, workout: UUID) async throws {
        try await remote.makeUsual(selection, slot: slot, workout: workout)
    }
}
