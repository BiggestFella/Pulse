import Foundation

struct PositionPair: Equatable {
    var first: UUID
    var second: UUID

    func other(than position: UUID) -> UUID? {
        if position == first { return second }
        if position == second { return first }
        return nil
    }
}

struct PositionPerformance: Decodable, Equatable {
    var variationId: UUID
    var trainedAt: Date
    var workoutName: String?
}

protocol PositionRepository {
    func pair(for exercise: UUID) async throws -> PositionPair?
    func save(pair: PositionPair?, for exercise: UUID) async throws
    func lastPerformance(for exercise: UUID, pair: PositionPair) async throws -> PositionPerformance?
    func makeUsual(_ selection: ExerciseSelection, slot: UUID, workout: UUID) async throws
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
        for session in store.sessions.sorted(by: { $0.startedAt > $1.startedAt }) where session.endedAt != nil {
            let set = session.sets.filter {
                $0.exerciseID == exercise && $0.countsAsDirectWorkingSet &&
                    ($0.variationID == pair.first || $0.variationID == pair.second)
            }.max(by: { $0.order < $1.order })
            if let id = set?.variationID {
                return PositionPerformance(variationId: id, trainedAt: session.startedAt, workoutName: session.workoutName)
            }
        }
        return nil
    }

    func makeUsual(_ selection: ExerciseSelection, slot: UUID, workout: UUID) async throws {
        try await store.gate()
        for p in store.programs.indices {
            guard let w = store.programs[p].workouts.firstIndex(where: { $0.id == workout }),
                  let s = store.programs[p].workouts[w].exercises.firstIndex(where: { $0.id == slot }) else { continue }
            store.programs[p].workouts[w].exercises[s].exercise = selection.exercise
            store.programs[p].workouts[w].exercises[s].variationID = selection.variationID
            return
        }
        throw RepositoryError.notFound
    }
}
