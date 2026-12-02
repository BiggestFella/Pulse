import Foundation

struct PositionPair: Codable, Equatable {
    var first: UUID
    var second: UUID

    func other(than position: UUID) -> UUID? {
        if position == first { return second }
        if position == second { return first }
        return nil
    }
}

struct PositionPerformance: Codable, Equatable {
    var variationId: UUID
    var trainedAt: Date
    var workoutName: String?
    var sessionId: UUID
    var setId: UUID
    var setOrder: Int

    /// Match the RPC ordering when timestamps collide or positions change mid-session.
    static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.trainedAt != rhs.trainedAt { return lhs.trainedAt > rhs.trainedAt }
        if lhs.sessionId != rhs.sessionId { return lhs.sessionId.uuidString < rhs.sessionId.uuidString }
        if lhs.setOrder != rhs.setOrder { return lhs.setOrder > rhs.setOrder }
        return lhs.setId.uuidString < rhs.setId.uuidString
    }

    static func latest(in sessions: [WorkoutSession], exercise: UUID, pair: PositionPair,
                       excluding setID: UUID? = nil) -> Self? {
        var latest: Self?
        for session in sessions where session.endedAt != nil {
            for set in session.sets where set.exerciseID == exercise && set.countsAsDirectWorkingSet && set.id != setID {
                guard let id = set.variationID, pair.other(than: id) != nil else { continue }
                let candidate = Self(variationId: id, trainedAt: session.startedAt, workoutName: session.workoutName,
                                     sessionId: session.id, setId: set.id, setOrder: set.order)
                if latest.map({ precedes(candidate, $0) }) ?? true { latest = candidate }
            }
        }
        return latest
    }
}

protocol PositionRepository {
    @MainActor var accountID: UUID? { get }
    func pair(for exercise: UUID) async throws -> PositionPair?
    func save(pair: PositionPair?, for exercise: UUID) async throws
    func lastPerformance(for exercise: UUID, pair: PositionPair) async throws -> PositionPerformance?
    func makeUsual(_ selection: ExerciseSelection, slot: UUID, workout: UUID) async throws
}



extension PositionRepository {
    @MainActor var accountID: UUID? { nil }
}

@MainActor
final class InMemoryPositionRepository: PositionRepository {
    private let store: MockStore
    private var pairs: [UUID: PositionPair] = [:]
    init(store: MockStore) { self.store = store }

    func pair(for exercise: UUID) async throws -> PositionPair? {
        try await store.gate()
        return pairs[exercise]
    }

    func save(pair: PositionPair?, for exercise: UUID) async throws {
        try await store.gate()
        guard pair == nil || pair?.first != pair?.second else { throw RepositoryError.notFound }
        pairs[exercise] = pair
    }

    func lastPerformance(for exercise: UUID, pair: PositionPair) async throws -> PositionPerformance? {
        try await store.gate()
        return PositionPerformance.latest(in: store.sessions, exercise: exercise, pair: pair)
    }

    func makeUsual(_ selection: ExerciseSelection, slot: UUID, workout: UUID) async throws {
        try await store.gate()
        for p in store.programs.indices {
            guard let w = store.programs[p].workouts.firstIndex(where: { $0.id == workout }),
                  let s = store.programs[p].workouts[w].exercises.firstIndex(where: { $0.id == slot }) else { continue }
            var item = store.programs[p].workouts[w].exercises[s]
            if item.exercise.id != selection.exercise.id || item.variationID != selection.variationID {
                item.exercise = selection.exercise
                item.variationID = selection.variationID
                for index in item.sets.indices { item.sets[index].weight = nil }
                store.programs[p].workouts[w].exercises[s] = item
            }
            return
        }
        throw RepositoryError.notFound
    }
}
