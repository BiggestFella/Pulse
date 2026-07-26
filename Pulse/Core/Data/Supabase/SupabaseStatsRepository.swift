import Foundation
import Supabase

/// Range-scoped aggregations for the Stats tab, derived client-side from logged
/// sessions via `WorkoutAnalytics`. Mirrors `InMemoryStatsRepository`, fetching
/// the user's sessions / catalog / schedule from Supabase. No stored aggregates.
struct SupabaseStatsRepository: StatsRepository {
    let client: SupabaseClient
    private var cal: Calendar { SampleData.calendar }

    private func sessionsInRange(_ sessions: [WorkoutSession], _ range: StatRange) -> [WorkoutSession] {
        // Range→date math lives in WorkoutAnalytics (BAK-231).
        guard let start = WorkoutAnalytics.windowStart(range, calendar: cal) else { return sessions }
        return sessions.filter { $0.startedAt > start }
    }

    private func bucketKey(_ date: Date, _ range: StatRange) -> Date {
        switch range {
        case .d7, .d30:
            return cal.startOfDay(for: date)
        case .m3:
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return cal.date(from: comps)!
        case .year, .all:
            let comps = cal.dateComponents([.year, .month], from: date)
            return cal.date(from: comps)!
        }
    }

    func volumeSeries(range: StatRange) async throws -> [VolumePoint] {
        let sessions = sessionsInRange(try await allSessions(), range)
        var totals: [Date: Double] = [:]
        for session in sessions {
            totals[bucketKey(session.startedAt, range), default: 0] += WorkoutAnalytics.sessionVolume(session)
        }
        return totals.map { key, volume in
            VolumePoint(date: key,
                        label: WorkoutAnalytics.bucketLabel(for: key, range: range, calendar: cal),
                        volume: volume)
        }
        .sorted { $0.date < $1.date }
    }

    func summary(range: StatRange) async throws -> StatsSummary {
        // One shared sessions fetch feeds the range counts, the PR derivation
        // AND the streak — previously three separate full pulls of
        // sessions + session_sets, all serial (BAK-213). The catalog and plan
        // fetches fan out alongside it.
        async let sessionsFetch = allSessions()
        async let exercisesFetch = allExercises()
        async let planFetch = SupabaseScheduleRepository(client: client).fullSchedule()
        let (fetched, exercises, plan) = try await (sessionsFetch, exercisesFetch, planFetch)

        let sessions = sessionsInRange(fetched, range)
        let durations = sessions.compactMap { s -> TimeInterval? in
            s.endedAt.map { $0.timeIntervalSince(s.startedAt) }
        }
        let avg = durations.isEmpty ? 0 : durations.reduce(0, +) / Double(durations.count)
        let newPRs = SupabasePRRepository(client: client)
            .newPRs(in: range, sessions: fetched, exercises: exercises).count
        let completedDays = Set(fetched
            .filter { $0.endedAt != nil }
            .map { cal.startOfDay(for: $0.startedAt) })
        let streak = WorkoutAnalytics.streak(plan: plan, completedDays: completedDays,
                                             asOf: Date(), calendar: cal)
        return StatsSummary(sessions: sessions.count, newPRs: newPRs,
                            averageDuration: avg, streak: streak)
    }

    func volumeByMuscle(range: StatRange) async throws -> [MuscleVolume] {
        let muscleByExercise = Dictionary(uniqueKeysWithValues:
            try await allExercises().map { ($0.id, $0.muscleGroup) })
        let sessions = sessionsInRange(try await allSessions(), range)
        var totals: [String: Double] = [:]
        for session in sessions {
            for set in session.sets {
                guard let muscle = muscleByExercise[set.exerciseID] else { continue }
                totals[muscle, default: 0] += WorkoutAnalytics.setVolume(set)
            }
        }
        return totals.filter { $0.value > 0 }
                     .map { MuscleVolume(muscleGroup: $0.key, volume: $0.value) }
                     .sorted { $0.volume > $1.volume }
    }

    func currentStreak(asOf now: Date) async throws -> Int {
        let completedDays = Set(try await allSessions()
            .filter { $0.endedAt != nil }
            .map { cal.startOfDay(for: $0.startedAt) })
        let plan = try await SupabaseScheduleRepository(client: client).fullSchedule()
        return WorkoutAnalytics.streak(plan: plan, completedDays: completedDays,
                                       asOf: now, calendar: cal)
    }

    func exerciseVolumeHistory(_ exerciseID: Exercise.ID, lastN: Int) async throws -> [VolumePoint] {
        let relevant = try await allSessions()
            .filter { $0.sets.contains { $0.exerciseID == exerciseID } }
            .sorted { $0.startedAt < $1.startedAt }
            .suffix(lastN)
        return relevant.map { session in
            let vol = session.sets.filter { $0.exerciseID == exerciseID }
                                  .reduce(0) { $0 + WorkoutAnalytics.setVolume($1) }
            return VolumePoint(date: session.startedAt,
                               label: WorkoutAnalytics.dayMonthLabel(for: session.startedAt, calendar: cal),
                               volume: vol)
        }
    }

    private struct SessionIDRow: Decodable { let id: UUID }

    /// Fixed-format timestamp for PostgREST `timestamptz` filters.
    private static let timestampFmt = ISO8601DateFormatter()

    func e1rmSeries(exercise exerciseID: Exercise.ID, range: StatRange) async throws -> [E1RMPoint] {
        // Both filters pushed server-side (the BAK-213 pattern shared with
        // `SupabaseSessionRepository.lastSessions`): the `!inner` embed narrows
        // to sessions containing this exercise, `gte(started_at)` applies the
        // range window — no full-history pull as logging accumulates. Then
        // hydrate just those sessions and reduce per-session best e1RM locally.
        var idQuery = client.from("sessions")
            .select("id,session_sets!inner(exercise_id)")
            .eq("session_sets.exercise_id", value: exerciseID.uuidString)
        if let start = WorkoutAnalytics.windowStart(range, calendar: cal) {
            idQuery = idQuery.gte("started_at", value: Self.timestampFmt.string(from: start))
        }
        let idRows: [SessionIDRow] = try await idQuery.execute().value
        guard !idRows.isEmpty else { return [] }
        let rows: [SessionReadRow] = try await client
            .from("sessions").select("*,session_sets(*)")
            .in("id", values: idRows.map(\.id.uuidString))
            .execute().value
        return WorkoutAnalytics.e1rmPoints(for: exerciseID,
                                           sessions: rows.map { $0.toModel() }, calendar: cal)
    }

    private func allSessions() async throws -> [WorkoutSession] {
        try await SupabaseSessionRepository(client: client).fetchSessions(limit: nil)
    }
    /// Archived rows included on purpose: every one of these uses is a *read of
    /// history* (muscle bucket for a logged set, default variation for a derived
    /// PR), and an exercise the user archived still has sets logged against it.
    /// `fetchCatalog()` here would drop that volume out of `volumeByMuscle`
    /// entirely — the same defect as resolving a name from the pick-list catalog.
    private func allExercises() async throws -> [Exercise] {
        try await SupabaseExerciseRepository(client: client).fetchAllIncludingArchived()
    }
}
