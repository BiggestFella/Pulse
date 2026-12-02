import Foundation
import Observation

@MainActor
@Observable
final class CoverageTrialModel {
    private let preferences: any CoverageRepository
    private let sessions: any SessionRepository
    private let catalog: any ExerciseRepository
    private let bufferedSessions: () -> [WorkoutSession]
    private(set) var settings = CoverageSettings()
    private(set) var counts: [TrainingMuscle: MuscleCoverage] = [:]
    private(set) var weeklyCounts: [TrainingMuscle: MuscleCoverage] = [:]
    private(set) var exercises: [Exercise] = []
    private(set) var responses: [CoverageResponse] = []
    private(set) var loaded = false
    private(set) var historyReady = false
    private(set) var working = false
    private(set) var error: String?
    private var history: [WorkoutSession] = []
    private var asOf: Date = .now
    private var pendingResponse: CoverageResponse?

    init(preferences: any CoverageRepository, sessions: any SessionRepository, catalog: any ExerciseRepository,
         bufferedSessions: @escaping () -> [WorkoutSession] = { [] }) {
        self.bufferedSessions = bufferedSessions
        self.preferences = preferences
        self.sessions = sessions
        self.catalog = catalog
    }

    func load(details: Bool = false) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let fresh = try await preferences.settings()
            try Task.checkCancellation()
            settings = fresh
            loaded = true
            if details || !settings.targets.isEmpty {
                async let recorded = sessions.fetchSessions(limit: nil)
                async let list = catalog.fetchCatalog()
                async let decisions = preferences.recentResponses()
                let (synced, available, feedback) = try await (recorded, list, decisions)
                let completed = WorkoutSession.mergingBuffered(bufferedSessions(), into: synced)
                let archived = Set(completed.flatMap { $0.sets.map(\.exerciseID) }).subtracting(available.map(\.id))
                let missing = archived.isEmpty ? [] : try await catalog.fetchExercises(ids: Array(archived))
                try Task.checkCancellation()
                history = completed
                exercises = available + missing
                responses = feedback
                asOf = .now
                historyReady = true
                recalculate()
            }
            error = nil
        } catch is CancellationError {
        } catch {
            historyReady = false
            self.error = "Couldn’t load muscle coverage. Try again."
        }
    }

    func save(_ draft: CoverageSettings) async -> Bool {
        guard !working else { return false }
        working = true
        defer { working = false }
        do {
            try await preferences.save(draft)
            settings = draft
            recalculate()
            error = nil
            return true
        } catch {
            self.error = "Couldn’t save these trial settings. Try again."
            return false
        }
    }

    private func recalculate() {
        counts = CoverageCalculator.summarize(sessions: history, exercises: exercises, settings: settings,
                                              asOf: asOf, calendar: .current)
        if settings.lookbackDays == 7 {
            weeklyCounts = counts
        } else {
            var week = settings
            week.lookbackDays = 7
            weeklyCounts = CoverageCalculator.summarize(sessions: history, exercises: exercises, settings: week,
                                                       asOf: asOf, calendar: .current)
        }
    }

    var candidate: TrainingMuscle? {
        guard historyReady, !counts.isEmpty else { return nil }
        return CoverageCalculator.candidate(counts, settings: settings)
    }

    func hasResponseToday(for workout: UUID) -> Bool {
        responses.contains {
            $0.planned == workout && $0.mode == settings.mode && $0.muscle == candidate &&
            $0.minimumDays == settings.minimumDays && $0.minimumShortfall == settings.minimumShortfall &&
            $0.lookbackDays == settings.lookbackDays && Calendar.current.isDateInToday($0.date)
        }
    }

    func respond(_ decision: CoverageResponse.Decision, action: String, reason: String, workout: UUID) async -> Bool {
        guard !working else { return false }
        working = true
        defer { working = false }
        let muscle = candidate
        var feedback = CoverageResponse(date: .now, planned: workout, mode: settings.mode, muscle: muscle,
            sets: muscle.flatMap { counts[$0]?.sets } ?? 0,
            target: muscle.map { CoverageCalculator.target(for: $0, settings: settings) } ?? 0,
            lastTrained: muscle.flatMap { counts[$0]?.lastTrained }, lookbackDays: settings.lookbackDays,
            minimumShortfall: settings.minimumShortfall, minimumDays: settings.minimumDays,
            decision: decision, action: action, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines))
        if let pendingResponse, pendingResponse.planned == workout, pendingResponse.mode == settings.mode {
            feedback.id = pendingResponse.id
        }
        pendingResponse = feedback
        do {
            try await preferences.record(feedback)
            responses.removeAll { $0.id == feedback.id }
            responses.insert(feedback, at: 0)
            pendingResponse = nil
            error = nil
            return true
        } catch {
            self.error = "Couldn’t save your trial response. Try again."
            return false
        }
    }
}
