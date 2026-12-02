import Foundation

@MainActor
struct InMemorySessionRepository: SessionRepository {
    let store: MockStore
    var workoutHistory: MockHistoryRepository?

    func startSession(workoutID: Workout.ID, workoutName: String?, at: Date) async throws -> WorkoutSession {
        try await store.gate()
        let session = WorkoutSession(workoutID: workoutID, workoutName: workoutName,
                                     startedAt: at, endedAt: nil, sets: [])
        store.sessions.append(session)
        return session
    }
    func appendSet(_ set: SessionSet, to sessionID: WorkoutSession.ID) async throws {
        try await store.gate()
        guard let i = store.sessions.firstIndex(where: { $0.id == sessionID }) else {
            throw RepositoryError.notFound
        }
        // The whole SessionSet is stored by value, so `rir` (and any future
        // field) is preserved on read-back — a refactor must keep this verbatim.
        store.sessions[i].sets.append(set)
    }
    func correctSet(_ set: SessionSet, in sessionID: WorkoutSession.ID) async throws {
        try await store.gate()
        guard let session = store.sessions.firstIndex(where: { $0.id == sessionID }),
              let index = store.sessions[session].sets.firstIndex(where: { $0.id == set.id }) else {
            throw RepositoryError.notFound
        }
        store.sessions[session].sets[index] = store.sessions[session].sets[index].applyingCorrection(set)
        try await workoutHistory?.record(store.sessions[session])
    }

    func finishSession(id: WorkoutSession.ID, endedAt: Date) async throws -> WorkoutSession {
        try await store.gate()
        guard let i = store.sessions.firstIndex(where: { $0.id == id }) else {
            throw RepositoryError.notFound
        }
        store.sessions[i].endedAt = endedAt
        return store.sessions[i]
    }
    func fetchSessions(limit: Int?) async throws -> [WorkoutSession] {
        try await store.gate()
        let sorted = store.sessions.sorted { $0.startedAt > $1.startedAt }
        if let limit { return Array(sorted.prefix(limit)) }
        return sorted
    }
    func fetchSession(id: WorkoutSession.ID) async throws -> WorkoutSession? {
        try await store.gate(); return store.sessions.first { $0.id == id }
    }
    func fetchSession(containingSet id: SessionSet.ID) async throws -> WorkoutSession? {
        try await store.gate()
        return store.sessions.first { $0.sets.contains { $0.id == id } }
    }

    func lastSessions(forExercise: Exercise.ID, limit: Int) async throws -> [WorkoutSession] {
        try await store.gate()
        return store.sessions
            .filter { $0.sets.contains { $0.exerciseID == forExercise } }
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(limit).map { $0 }
    }
    func latestWorkingGroup(for setup: WorkoutSetup) async throws -> HistoricSetGroup? {
        try await store.gate()
        return setup.latest(in: store.sessions.filter { $0.endedAt != nil }.map {
            HistoricSetGroup(id: $0.id, date: $0.startedAt, sets: $0.sets)
        })
    }

    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws {
        try await store.gate()
        guard store.machines.contains(where: { $0.id == machine.id && $0.exerciseID == exerciseID && $0.archivedAt == nil }),
              let s = store.sessions.firstIndex(where: { $0.id == sessionID }),
              let i = store.sessions[s].sets.firstIndex(where: {
                  $0.id == setID && $0.exerciseID == exerciseID && $0.machineID == nil
              }) else { throw RepositoryError.notFound }
        store.sessions[s].sets[i].machineID = machine.id
        store.sessions[s].sets[i].loadConvention = machine.convention
    }

    func deleteSession(id: WorkoutSession.ID) async throws {
        try await store.gate(); store.sessions.removeAll { $0.id == id }
    }
}
