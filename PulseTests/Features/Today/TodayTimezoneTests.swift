import XCTest
@testable import Pulse

/// BAK-68 — Today must resolve "today" in the device's timezone, the same way the
/// Plan tab and `SupabaseScheduleRepository` (which formats dates with
/// `TimeZone.current`) do. Before the fix, `TodaySnapshotComposer` resolved the day
/// with `SampleData.calendar` (UTC), so for a user east of UTC the early-morning
/// "today" fell on the previous UTC day → the scheduled workout was missed → Rest Day.
///
/// The in-memory mock schedule repo keys by UTC, so it can't surface this. These tests
/// use a stub keyed by a *fixed* local zone (mimicking the Supabase date formatting),
/// which makes the boundary deterministic regardless of the machine's own timezone.
@MainActor
final class TodayTimezoneTests: XCTestCase {

    /// A schedule keyed by the local calendar day in a *fixed* zone — like
    /// `SupabaseScheduleRepository.dateFmt` (`TimeZone.current`) on the live path.
    private final class LocalDayScheduleStub: ScheduleRepository {
        private let fmt: DateFormatter
        private var plans: [String: DayPlan] = [:]
        init(secondsFromGMT: Int) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: secondsFromGMT)!
            f.dateFormat = "yyyy-MM-dd"
            fmt = f
        }
        func setLocalPlan(_ plan: DayPlan, forDayContaining date: Date) {
            plans[fmt.string(from: date)] = plan
        }
        func plan(for date: Date) async throws -> DayPlan? { plans[fmt.string(from: date)] }
        func upcoming(from date: Date, days: Int) async throws -> [(date: Date, plan: DayPlan)] { [] }
        func setPlan(_ plan: DayPlan?, on date: Date) async throws {
            plans[fmt.string(from: date)] = plan
        }
    }

    // Today, built with the device (UTC+10) calendar, resolves a workout scheduled
    // for the local day even in the early morning — when UTC is still "yesterday".
    func testTodayResolvesScheduleInTheInjectedTimezone() async throws {
        let plus10 = 10 * 3600
        let store = MockStore(seeded: true)
        let workouts = InMemoryWorkoutRepository(store: store)
        let target = try await workouts.fetchWorkouts().first!

        let schedule = LocalDayScheduleStub(secondsFromGMT: plus10)
        // 2026-06-18 08:00 +10:00  ==  2026-06-17 22:00 UTC  (UTC still on the 17th)
        let now = ISO8601DateFormatter().date(from: "2026-06-18T08:00:00+10:00")!
        schedule.setLocalPlan(.workout(target.id), forDayContaining: now)   // stored under "2026-06-18"

        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(secondsFromGMT: plus10)!

        let model = TodayModel(
            programs: InMemoryProgramRepository(store: store),
            workouts: workouts,
            stats: InMemoryStatsRepository(store: store),
            schedule: schedule,
            sessions: InMemorySessionRepository(store: store),
            user: InMemoryUserRepository(),
            now: now,
            calendar: local)                       // the fix threads this through to the composer
        await model.load()

        XCTAssertEqual(model.today?.workoutID, target.id,
                       "Today must resolve the workout scheduled for the local day, not the UTC day")
    }
}
