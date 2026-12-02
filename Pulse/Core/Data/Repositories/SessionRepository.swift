import Foundation

/// Logged workout sessions. Mutating methods return the persisted entity so
/// server-assigned ids/timestamps round-trip.
protocol SessionRepository {
    /// `workoutName` is the display-name snapshot stored on the session so
    /// history outlives template deletion (BAK-211); pass the template's name
    /// when known.
    func startSession(workoutID: Workout.ID, workoutName: String?, at: Date) async throws -> WorkoutSession
    func appendSet(_ set: SessionSet, to sessionID: WorkoutSession.ID) async throws
    func correctSet(_ set: SessionSet, in sessionID: WorkoutSession.ID) async throws
    func finishSession(id: WorkoutSession.ID, endedAt: Date) async throws -> WorkoutSession
    func fetchSessions(limit: Int?) async throws -> [WorkoutSession]
    func fetchSession(id: WorkoutSession.ID) async throws -> WorkoutSession?
    func fetchSession(containingSet id: SessionSet.ID) async throws -> WorkoutSession?
    func lastSessions(forExercise: Exercise.ID, limit: Int) async throws -> [WorkoutSession]
    func latestWorkingGroup(for setup: WorkoutSetup) async throws -> HistoricSetGroup?
    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws
    func deleteSession(id: WorkoutSession.ID) async throws
}

extension SessionRepository {
    /// Back-compat overload for call sites without a name at hand.
    func startSession(workoutID: Workout.ID, at: Date) async throws -> WorkoutSession {
        try await startSession(workoutID: workoutID, workoutName: nil, at: at)
    }
}
