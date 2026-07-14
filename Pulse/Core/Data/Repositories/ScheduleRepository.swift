import Foundation

/// The Plan calendar. `setPlan(nil, on:)` clears a day.
protocol ScheduleRepository {
    func plan(for date: Date) async throws -> DayPlan?
    /// Batched `plan(for:)`: the result is keyed by the exact dates passed in,
    /// with `result[d] == plan(for: d)` for every `d`. Lets a month view load in
    /// one round-trip instead of one per day (BAK-213).
    func plans(on dates: [Date]) async throws -> [Date: DayPlan]
    func upcoming(from date: Date, days: Int) async throws -> [(date: Date, plan: DayPlan)]
    func setPlan(_ plan: DayPlan?, on date: Date) async throws
}

extension ScheduleRepository {
    /// Per-day fallback so lightweight test doubles conform for free; the real
    /// repositories override with a single ranged query.
    func plans(on dates: [Date]) async throws -> [Date: DayPlan] {
        var result: [Date: DayPlan] = [:]
        for date in dates {
            if let plan = try await plan(for: date) { result[date] = plan }
        }
        return result
    }
}
