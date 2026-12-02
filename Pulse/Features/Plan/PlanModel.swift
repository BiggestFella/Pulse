import Foundation

@MainActor
@Observable
final class PlanModel {
    enum ViewMode { case calendar, agenda }
    enum LoadState { case loading, loaded, failed }

    // Toggle (in-memory only, per product decision).
    var mode: ViewMode = .calendar
    private(set) var loadState: LoadState = .loading

    // Calendar
    private(set) var month: MonthContext
    /// Canonical schedule keyed by start-of-day `Date`. Covers the displayed
    /// month plus the 7-day agenda window, which can spill into the next month
    /// (BAK-210) — day-of-month alone is ambiguous across that boundary.
    private(set) var scheduleByDate: [Date: ScheduledDay] = [:]
    private(set) var summary = MonthSummary(done: 0, planned: 0)

    /// Month-grid projection keyed by day-of-month within the displayed month.
    var schedule: [Int: ScheduledDay] {
        var map: [Int: ScheduledDay] = [:]
        for (date, entry) in scheduleByDate
        where calendar.isDate(date, equalTo: now, toGranularity: .month) {
            map[calendar.component(.day, from: date)] = entry
        }
        return map
    }

    // Agenda
    private(set) var agenda: [AgendaEntry] = []

    // Sheet
    var scheduleSheetDate: Date?   // non-nil == sheet presented (start-of-day)
    /// One-line failure message shown inside the schedule sheet when a write
    /// fails; the sheet stays open so the user can retry or cancel (BAK-228).
    private(set) var scheduleSaveError: String?
    private(set) var savedWorkouts: [SavedWorkoutRef] = []

    /// Wired by the app shell to launch the active workout flow (BAK-14).
    var onStartWorkout: () -> Void = {}

    private let rollingCycles: (any RollingCycleRepository)?
    private let sessions: (any SessionRepository)?
    private let bufferedSessions: () -> [WorkoutSession]
    private var cycle: RollingCycle?
    private var history: [WorkoutSession] = []
    private let scheduleRepo: any ScheduleRepository
    private let workoutRepo: any WorkoutRepository
    private let calendar: Calendar
    private let now: Date
    private var workoutNames: [Workout.ID: String] = [:]

    init(schedule: any ScheduleRepository,
         workouts: any WorkoutRepository,
         rollingCycles: (any RollingCycleRepository)? = nil,
         sessions: (any SessionRepository)? = nil,
         bufferedSessions: @escaping () -> [WorkoutSession] = { [] },
         calendar: Calendar = .current,
         now: Date = Date()) {
        self.rollingCycles = rollingCycles
        self.sessions = sessions
        self.bufferedSessions = bufferedSessions
        self.scheduleRepo = schedule
        self.workoutRepo = workouts
        var cal = calendar
        cal.firstWeekday = 2 // Monday
        self.calendar = cal
        self.now = now
        self.month = MonthMath.context(for: now, calendar: cal)
    }

    func load() async {
        loadState = .loading
        do {
            let workouts = try await workoutRepo.fetchWorkouts()
            cycle = try await rollingCycles?.load()
            let synced = cycle == nil ? [] : try await sessions?.fetchSessions(limit: nil) ?? []
            history = WorkoutSession.mergingBuffered(bufferedSessions(), into: synced)
            workoutNames = Dictionary(workouts.map { ($0.id, $0.name) },
                                      uniquingKeysWith: { lhs, _ in lhs })
            savedWorkouts = workouts.map {
                SavedWorkoutRef(id: $0.id, name: $0.name,
                                exerciseCount: $0.exercises.count)
            }
            try await buildSchedule()
            try await buildAgenda()
            recomputeSummary()
            loadState = .loaded
        } catch {
            scheduleByDate = [:]
            agenda = []
            summary = MonthSummary(done: 0, planned: 0)
            loadState = .failed
        }
    }

    private func buildSchedule() async throws {
        let workouts = try await workoutRepo.fetchWorkouts()
        // One batched fetch for the whole month instead of up to 31 serial
        // per-day round-trips (BAK-213).
        let dates = (1...month.daysInMonth).map { dateFor(day: $0) }
        let entries = try await scheduleRepo.plans(on: dates)
        var map: [Date: ScheduledDay] = [:]
        for date in dates {
            let plan = ScheduleResolver.plan(for: date, entry: entries[date],
                                             workouts: workouts, calendar: calendar, cycle: cycle,
                                             sessions: history, today: now)
            map[date] = mapDay(date: date, plan: plan)
        }
        scheduleByDate = map
    }

    private func mapDay(date: Date, plan: DayPlan?) -> ScheduledDay {
        guard let plan else { return ScheduledDay(state: .empty, workoutName: nil) }
        switch plan {
        case .done:
            return ScheduledDay(state: .done, workoutName: nil)
        case .rest:
            return ScheduledDay(state: .empty, workoutName: "Rest", isRest: true)
        case .workout(let id):
            let name = workoutNames[id]
            let state: DayState = calendar.isDate(date, inSameDayAs: now) ? .today : .plan
            return ScheduledDay(state: state, workoutName: name)
        }
    }

    private func buildAgenda() async throws {
        let workouts = try await workoutRepo.fetchWorkouts()
        // Refresh workoutNames so agenda name lookups are up-to-date.
        for w in workouts { workoutNames[w.id] = w.name }
        var rows: [AgendaEntry] = []
        // Batched like buildSchedule: one fetch for the 7-day window (BAK-213).
        let dates = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: startOfDay(now))! }
        let entries = try await scheduleRepo.plans(on: dates)
        for (offset, date) in dates.enumerated() {
            let day = calendar.component(.day, from: date)
            let isToday = offset == 0
            let plan = ScheduleResolver.plan(for: date, entry: entries[date],
                                             workouts: workouts, calendar: calendar, cycle: cycle,
                                             sessions: history, today: now)
            // Keep the canonical schedule covering the agenda window too, so
            // sheet lookups on next-month days resolve correctly (BAK-210).
            scheduleByDate[date] = mapDay(date: date, plan: plan)
            switch plan {
            case .workout(let id):
                let name = workoutNames[id]
                rows.append(AgendaEntry(date: date, day: day,
                                        dow: dow(date),
                                        name: name,
                                        sub: subFor(workoutID: id),
                                        isToday: isToday, isRest: false))
            case .done:
                rows.append(AgendaEntry(date: date, day: day, dow: dow(date),
                                        name: "Completed", sub: nil,
                                        isToday: isToday, isRest: false, isDone: true))
            case .rest:
                rows.append(AgendaEntry(date: date, day: day, dow: dow(date),
                                        name: "Rest", sub: "RECOVERY",
                                        isToday: isToday, isRest: true))
            case nil:
                rows.append(AgendaEntry(date: date, day: day, dow: dow(date),
                                        name: nil, sub: nil,
                                        isToday: isToday, isRest: false))
            }
        }
        agenda = rows
    }

    private func recomputeSummary() {
        // Only the displayed month counts toward THIS MONTH — the agenda window
        // can contain next-month days (BAK-210).
        let monthDays = scheduleByDate
            .filter { calendar.isDate($0.key, equalTo: now, toGranularity: .month) }
            .values
        let done = monthDays.filter { $0.state == .done }.count
        let plan = monthDays.filter { $0.state == .plan || $0.state == .today }.count
        summary = MonthSummary(done: done, planned: done + plan)
    }

    // MARK: - Sheet display strings

    /// Eyebrow for the Schedule sheet header, e.g. "MAY 15 · 2026".
    /// Derived from the sheet's actual date so agenda days that spill into the
    /// next month label correctly (BAK-210).
    func sheetEyebrow(for date: Date) -> String {
        let ctx = MonthMath.context(for: date, calendar: calendar)
        let day = calendar.component(.day, from: date)
        return "\(ctx.monthAbbrevUpper) \(day) · \(String(ctx.year))"
    }

    /// Title reflects the day's state (AC-7).
    func sheetTitle(for date: Date) -> String {
        switch scheduleByDate[startOfDay(date)]?.state {
        case .done:  return "Completed."
        case .plan, .today: return "Scheduled."
        default:     return "Schedule a day."
        }
    }

    /// Nil-safe header strings for the currently presented sheet.
    var sheetEyebrowText: String { sheetEyebrow(for: scheduleSheetDate ?? now) }
    var sheetTitleText: String { sheetTitle(for: scheduleSheetDate ?? now) }

    // MARK: - Interactions

    /// Calendar-grid entry point: day-of-month within the displayed month.
    func selectDay(_ day: Int) {
        select(date: dateFor(day: day))
    }

    /// Canonical entry point — agenda rows may reference days outside the
    /// displayed month (BAK-210).
    func select(date: Date) {
        let key = startOfDay(date)
        guard let entry = scheduleByDate[key] else { return }
        if entry.state == .today {
            onStartWorkout()
        } else {
            scheduleSaveError = nil
            scheduleSheetDate = key
        }
    }

    func assign(date: Date, workout: SavedWorkoutRef) async {
        await mutate(date: date, plan: .workout(workout.id))
    }

    func assignRestDay(_ date: Date) async {
        await mutate(date: date, plan: .rest)
    }

    func clear(date: Date) async {
        // A done day can never be cleared.
        guard scheduleByDate[startOfDay(date)]?.state != .done else {
            scheduleSheetDate = nil
            return
        }
        await mutate(date: date, plan: nil)
    }

    private func mutate(date: Date, plan: DayPlan?) async {
        let key = startOfDay(date)
        scheduleSaveError = nil
        do {
            try await scheduleRepo.setPlan(plan, on: key)
            // Resolve the refreshed cell the same way buildSchedule does (specific
            // entry → recurring weekday → empty), so clearing a recurring day shows
            // its recurrence rather than a stale empty cell.
            let entry = try await scheduleRepo.plan(for: key)
            let workouts = try await workoutRepo.fetchWorkouts()
            let resolved = ScheduleResolver.plan(for: key, entry: entry,
                                                 workouts: workouts, calendar: calendar, cycle: cycle,
                                                 sessions: history, today: now)
            scheduleByDate[key] = mapDay(date: key, plan: resolved)
            recomputeSummary()
            try await buildAgenda()
            scheduleSheetDate = nil   // success — only now does the sheet close
        } catch {
            // Keep the sheet open with a one-line error so a failed write never
            // reads as a successful save; the user can retry or cancel (BAK-228).
            scheduleSaveError = "Couldn't save. Check your connection and try again."
        }
    }

    // MARK: - Helpers

    private func dateFor(day: Int) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: now)
        return calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: day))!
    }
    private func startOfDay(_ d: Date) -> Date { calendar.startOfDay(for: d) }
    private func dow(_ d: Date) -> String {
        let names = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]
        return names[calendar.component(.weekday, from: d) - 1]
    }
    private func subFor(workoutID: Workout.ID) -> String? {
        savedWorkouts.first { $0.id == workoutID }?.sub
    }
}
