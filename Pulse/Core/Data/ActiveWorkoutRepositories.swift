import Foundation

// Repository seam for the active-workout flow. BAK-6 owns the canonical
// `WorkoutRepository`/`ExerciseRepository`/`SessionRepository`; the active flow
// runs a self-contained sample workout (with failure/dropset/amrap sets the
// catalog doesn't carry), so it uses these small flow-local protocols instead of
// colliding with the BAK-6 names.

/// Same-muscle-group alternatives for the Swap sheet.
protocol SwapAlternativesProviding {
    func alternatives(muscleGroup: String) async throws -> [Exercise]
}

/// Recent logged sets for the History sheet.
protocol HistoryRepository {
    func recentSets(exerciseID: Exercise.ID) async throws -> [SessionSet]
}

/// Persists a finished session. Real wiring is BAK-6's `SessionRepository`; this
/// is the stub seam the flow writes to until that integration lands.
protocol SessionWriter {
    func save(_ session: WorkoutSession) async throws
}

// MARK: - Real adapters (BAK-42)
//
// Bridge the canonical BAK-6 repositories to the flow-local protocols so the live
// (non-mock) active session uses real swap alternatives + logged-set history. The
// mock impls in `ActiveWorkoutMocks` stay for the `-uiMock` / preview / test path.

/// Swap alternatives from the real catalog: same-muscle-group exercises.
struct CatalogSwapAlternatives: SwapAlternativesProviding {
    let exercises: any ExerciseRepository
    func alternatives(muscleGroup: String) async throws -> [Exercise] {
        try await exercises.fetchExercises(muscleGroup: muscleGroup)
    }
}

/// Progression history from the real session log: the user's recently-logged sets
/// for an exercise (newest session first), flattened to drive suggestions + PR
/// baselines.
struct SessionHistory: HistoryRepository {
    let sessions: any SessionRepository
    var sessionLimit: Int = 10
    func recentSets(exerciseID: Exercise.ID) async throws -> [SessionSet] {
        let recent = try await sessions.lastSessions(forExercise: exerciseID, limit: sessionLimit)
        return recent
            .sorted { $0.startedAt > $1.startedAt }   // newest session first
            .flatMap { $0.sets.filter { $0.exerciseID == exerciseID } }
    }
}
