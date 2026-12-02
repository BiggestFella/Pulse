import Foundation

/// The queue is replayed from saved session outcomes. Preview, clock ticks and
/// starting a workout cannot change it. Each completion uses one matching slot.
struct RollingCycle: Codable, Equatable {
    let workoutIDs: [UUID]
    let restWeekdays: Set<Int>
    let startedAt: Date

    func next(workouts: [Workout], sessions: [WorkoutSession], through date: Date) -> UUID? {
        let available = Set(workouts.map(\.id))
        let order = workoutIDs.filter(available.contains)
        var remaining = order
        var seen = Set<UUID>()
        let completions = sessions.compactMap { session -> (id: UUID, workoutID: UUID, end: Date)? in
            guard let workoutID = session.workoutID, let end = session.endedAt,
                  session.startedAt >= startedAt, end <= date,
                  session.countsTowardRotation == true, !session.sets.isEmpty,
                  seen.insert(session.id).inserted else { return nil }
            return (session.id, workoutID, end)
        }.sorted { lhs, rhs in
            lhs.end == rhs.end ? lhs.id.uuidString < rhs.id.uuidString : lhs.end < rhs.end
        }
        for completion in completions {
            guard let index = remaining.firstIndex(of: completion.workoutID) else { continue }
            remaining.remove(at: index)
            if remaining.isEmpty { remaining = order }
        }
        return remaining.first
    }

    func plan(on date: Date, today: Date, entry: DayPlan?, workouts: [Workout],
              sessions: [WorkoutSession], calendar: Calendar) -> DayPlan? {
        let completed = sessions.filter {
            $0.endedAt != nil && !$0.sets.isEmpty && calendar.isDate(date, inSameDayAs: $0.startedAt)
        }
        if case let .workout(id)? = entry,
           let performed = completed.first(where: { $0.workoutID == id && $0.startedAt >= startedAt }) {
            return .done(performed.id)
        }
        if let entry { return entry }
        guard calendar.startOfDay(for: date) >= calendar.startOfDay(for: startedAt) else {
            return ScheduleResolver.plan(for: date, entry: nil, workouts: workouts, calendar: calendar)
        }
        if let session = completed.first { return .done(session.id) }
        if restWeekdays.contains(ScheduleResolver.appWeekday(of: date, calendar: calendar)) { return .rest }
        // Future cycle workouts have no fixed dates. Only Today receives the next slot.
        guard calendar.isDate(date, inSameDayAs: today) else { return nil }
        return next(workouts: workouts, sessions: sessions, through: today).map(DayPlan.workout)
    }
}
