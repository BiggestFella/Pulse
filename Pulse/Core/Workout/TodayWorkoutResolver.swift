import Foundation

@MainActor
enum TodayWorkoutResolver {
    /// The hydrated workout to launch for `date`, or nil if today is rest/empty/done.
    static func workout(on date: Date, schedule: any ScheduleRepository,
                        workouts: any WorkoutRepository, calendar: Calendar,
                        rollingCycles: (any RollingCycleRepository)? = nil,
                        sessions: (any SessionRepository)? = nil,
                        bufferedSessions: [WorkoutSession] = []) async throws -> Workout? {
        let day = calendar.startOfDay(for: date)
        let entry = try await schedule.plan(for: day)
        let all = try await workouts.fetchWorkouts()
        let cycle = try await rollingCycles?.load()
        let synced = cycle == nil ? [] : try await sessions?.fetchSessions(limit: nil) ?? []
        let history = WorkoutSession.mergingBuffered(bufferedSessions, into: synced)
        guard case let .workout(id)? = ScheduleResolver.plan(for: day, entry: entry,
                                                             workouts: all, calendar: calendar, cycle: cycle,
                                                             sessions: history, today: date)
        else { return nil }
        return try await workouts.fetchWorkout(id: id)
    }
}
