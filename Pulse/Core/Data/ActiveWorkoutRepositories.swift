import Foundation

// Repository seam for the active-workout flow. BAK-6 owns the canonical
// `WorkoutRepository`/`ExerciseRepository`/`SessionRepository`; the active flow
// runs a self-contained sample workout (with failure/dropset/amrap sets the
// catalog doesn't carry), so it uses these small flow-local protocols instead of
// colliding with the BAK-6 names.

/// The exercise catalog backing the Swap sheet. The sheet shows the full picker
/// pre-filtered to the current exercise's muscle group (related lifts first),
/// with search / "All" to swap for *any* exercise — so the flow needs the whole
/// catalog, not just one muscle group.
protocol SwapCatalogProviding {
    func catalog() async throws -> [Exercise]
}

/// One prior session's sets for an exercise, keeping the session identity the
/// old flat `recentSets` used to discard — the History sheet dates each row and
/// tints rows per session/day, which needs to know where sessions begin (BAK-310).
struct HistoricSetGroup: Codable, Equatable, Identifiable {
    var id: WorkoutSession.ID
    var date: Date
    var sets: [SessionSet]
}

/// Recent logged sets for the History sheet, grouped per prior session
/// (newest first). Progression suggestions and PR baselines consume the
/// flattened `recentSets` view and don't care about session bounds.
protocol HistoryRepository {
    func recentSetGroups(exerciseID: Exercise.ID, limit: Int) async throws -> [HistoricSetGroup]
    func latestWorkingGroup(for setup: WorkoutSetup) async throws -> HistoricSetGroup?
    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup]
}

extension HistoryRepository {
    func recentSetGroups(exerciseID: Exercise.ID, limit: Int) async throws -> [HistoricSetGroup] {
        Array(try await recentSetGroups(exerciseID: exerciseID).prefix(limit))
    }

    func latestWorkingGroup(for setup: WorkoutSetup) async throws -> HistoricSetGroup? {
        setup.latest(in: try await recentSetGroups(exerciseID: setup.exerciseID))
    }

    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws {
        throw RepositoryError.notImplemented
    }

    /// Flat view of `recentSetGroups`, newest session first — identical to the
    /// pre-BAK-310 contract, so every flat consumer is untouched.
    func recentSets(exerciseID: Exercise.ID) async throws -> [SessionSet] {
        try await recentSetGroups(exerciseID: exerciseID).flatMap(\.sets)
    }
}

/// Persists a finished session. Real wiring is BAK-6's `SessionRepository`; this
/// is the stub seam the flow writes to until that integration lands.
protocol SessionWriter {
    func save(_ session: WorkoutSession) async throws
}

// MARK: - Real adapters (BAK-42)
//
// Bridge the canonical BAK-6 repositories to the flow-local protocols so the live
// (non-mock) active session uses the real swap catalog + logged-set history. The
// mock impls in `ActiveWorkoutMocks` stay for the `-uiMock` / preview / test path.

/// Swap catalog from the real `ExerciseRepository`: the full exercise catalog,
/// which the Swap picker groups by muscle and filters/searches.
struct CatalogSwapAlternatives: SwapCatalogProviding {
    let exercises: any ExerciseRepository
    func catalog() async throws -> [Exercise] {
        try await exercises.fetchCatalog()
    }
}

/// Progression history from the real session log: the user's recently-logged sets
/// for an exercise (newest session first), one group per session — flattened by
/// the protocol extension to drive suggestions + PR baselines.
struct SessionHistory: HistoryRepository {
    let sessions: any SessionRepository
    var sessionLimit: Int = 10
    var pending: PendingWorkoutHistory? = nil

    func latestWorkingGroup(for setup: WorkoutSetup) async throws -> HistoricSetGroup? {
        guard let pending else { return try await sessions.latestWorkingGroup(for: setup) }
        return try await pending.latestWorkingGroup(for: setup) { try await sessions.latestWorkingGroup(for: setup) }
    }

    func tagUntaggedSet(_ setID: UUID, sessionID: UUID, exerciseID: UUID, machine: Machine) async throws {
        try await sessions.tagUntaggedSet(setID, sessionID: sessionID, exerciseID: exerciseID, machine: machine)
    }

    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        try await recentSetGroups(exerciseID: exerciseID, limit: sessionLimit)
    }

    func recentSetGroups(exerciseID: Exercise.ID, limit: Int) async throws -> [HistoricSetGroup] {
        let recent: [WorkoutSession]
        if let pending {
            recent = try await pending.read(exercise: exerciseID, fetch: {
                try await sessions.lastSessions(forExercise: exerciseID, limit: limit)
            }) { remote, receipts in
                let relevant = receipts.merged(with: remote ?? []).filter { $0.sets.contains { $0.exerciseID == exerciseID } }
                return relevant.isEmpty && remote == nil ? nil : Array(relevant.prefix(limit))
            } ?? []
        } else {
            recent = try await sessions.lastSessions(forExercise: exerciseID, limit: limit)
        }
        return recent
            .sorted { $0.startedAt > $1.startedAt }   // newest session first
            .map { HistoricSetGroup(id: $0.id, date: $0.startedAt,
                                    sets: $0.sets.filter { $0.exerciseID == exerciseID }) }
            .filter { !$0.sets.isEmpty }
    }
}
