import XCTest
@testable import Pulse

@MainActor
final class PlanModelInteractionTests: XCTestCase {
    private func cal() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal().date(from: DateComponents(year: y, month: m, day: d))!
    }
    private func makeModel(plans: [Int: DayPlan], workouts: [Workout])
        -> (PlanModel, FakeScheduleRepository) {
        let sched = FakeScheduleRepository(plansByDay: plans, calendar: cal())
        let lib = FakeWorkoutRepository(workouts: workouts)
        let model = PlanModel(schedule: sched, workouts: lib, calendar: cal(), now: date(2026, 5, 28))
        return (model, sched)
    }
    private func workout(_ name: String) -> Workout {
        Workout(name: name, order: 0, exercises: [])
    }

    func testSelectTodayLaunchesWorkoutAndDoesNotOpenSheet() async {
        let w = workout("Chest & Tris")
        let (model, _) = makeModel(plans: [28: .workout(w.id)], workouts: [w])
        await model.load()
        var launched = false
        model.onStartWorkout = { launched = true }
        model.selectDay(28)
        XCTAssertTrue(launched)
        XCTAssertNil(model.scheduleSheetDate)
    }

    func testSelectPlannedDayOpensSheet() async {
        let w = workout("Shoulders")
        let (model, _) = makeModel(plans: [29: .workout(w.id)], workouts: [w])
        await model.load()
        model.selectDay(29)
        XCTAssertEqual(model.scheduleSheetDate, date(2026, 5, 29))
    }

    func testSelectEmptyDayOpensSheet() async {
        let (model, _) = makeModel(plans: [:], workouts: [])
        await model.load()
        model.selectDay(15)
        XCTAssertEqual(model.scheduleSheetDate, date(2026, 5, 15))
    }

    func testSelectDoneDayOpensSheetNeverLaunches() async {
        let (model, _) = makeModel(plans: [20: .done(UUID())], workouts: [])
        await model.load()
        var launched = false
        model.onStartWorkout = { launched = true }
        model.selectDay(20)
        XCTAssertFalse(launched)
        XCTAssertEqual(model.scheduleSheetDate, date(2026, 5, 20))
    }

    /// Regression (PR #13 HIGH): a *completed today* must not launch a workout.
    /// Tapping today's calendar row / agenda row routes through selectDay, which
    /// for a done day opens the read-only sheet and never starts a workout.
    func testCompletedTodayDoesNotLaunchAndOpensSheet() async {
        // now = 2026-05-28, so day 28 is today; mark it done.
        let (model, _) = makeModel(plans: [28: .done(UUID())], workouts: [])
        await model.load()

        // The today calendar cell is rendered as .done, not .today.
        XCTAssertEqual(model.schedule[28]?.state, .done)

        // The today agenda row is flagged done -> AgendaListView treats it as
        // non-interactive (no launch CTA) and dims it.
        let todayEntry = model.agenda.first { $0.isToday }
        XCTAssertNotNil(todayEntry)
        XCTAssertTrue(todayEntry?.isDone == true)
        XCTAssertEqual(todayEntry?.name, "Completed")

        // Tapping (either row routes through selectDay) must NOT launch.
        var launched = false
        model.onStartWorkout = { launched = true }
        model.selectDay(28)
        XCTAssertFalse(launched, "Completed today must never launch a workout")
        XCTAssertEqual(model.scheduleSheetDate, date(2026, 5, 28), "Completed today opens read-only sheet")
        XCTAssertEqual(model.sheetTitle(for: date(2026, 5, 28)), "Completed.")
    }

    /// Sanity: a not-yet-done today still launches (the CTA path is preserved).
    func testNotDoneTodayStillLaunches() async {
        let w = workout("Push Day")
        let (model, _) = makeModel(plans: [28: .workout(w.id)], workouts: [w])
        await model.load()

        let todayEntry = model.agenda.first { $0.isToday }
        XCTAssertTrue(todayEntry?.isDone == false)

        var launched = false
        model.onStartWorkout = { launched = true }
        model.selectDay(28)
        XCTAssertTrue(launched)
        XCTAssertNil(model.scheduleSheetDate)
    }

    func testAssignUpdatesDayToPlanAndClosesSheet() async {
        let w = workout("Arms")
        let (model, _) = makeModel(plans: [:], workouts: [w])
        await model.load()
        model.scheduleSheetDate = date(2026, 5, 15)
        await model.assign(date: date(2026, 5, 15), workout: model.savedWorkouts[0])
        XCTAssertEqual(model.schedule[15]?.state, .plan)
        XCTAssertEqual(model.schedule[15]?.workoutName, "Arms")
        XCTAssertNil(model.scheduleSheetDate)
        XCTAssertEqual(model.summary.planned, 1)
    }

    func testAssignRestDayRecordsRestAndClosesSheet() async {
        let (model, _) = makeModel(plans: [:], workouts: [])
        await model.load()
        model.scheduleSheetDate = date(2026, 5, 16)
        await model.assignRestDay(date(2026, 5, 16))
        XCTAssertEqual(model.schedule[16]?.isRest, true)
        XCTAssertEqual(model.schedule[16]?.state, .empty)
        XCTAssertNil(model.scheduleSheetDate)
    }

    func testClearPlannedDayReturnsToEmptyAndClosesSheet() async {
        let w = workout("Legs")
        let (model, _) = makeModel(plans: [17: .workout(w.id)], workouts: [w])
        await model.load()
        model.scheduleSheetDate = date(2026, 5, 17)
        await model.clear(date: date(2026, 5, 17))
        XCTAssertEqual(model.schedule[17]?.state, .empty)
        XCTAssertNil(model.scheduleSheetDate)
    }

    func testClearDoneDayIsNoOp() async {
        let (model, sched) = makeModel(plans: [20: .done(UUID())], workouts: [])
        await model.load()
        model.scheduleSheetDate = date(2026, 5, 20)
        await model.clear(date: date(2026, 5, 20))
        XCTAssertEqual(model.schedule[20]?.state, .done)
        XCTAssertNotNil(sched.plansByDay[20]) // entry untouched
        XCTAssertNil(model.scheduleSheetDate)
    }

    // MARK: - Failed writes (BAK-228)

    /// A failed schedule write must not close the sheet as if it saved: the
    /// sheet stays open with a one-line error, and retrying after recovery works.
    func testFailedAssignKeepsSheetOpenWithErrorAndAllowsRetry() async {
        let w = workout("Arms")
        let (model, sched) = makeModel(plans: [:], workouts: [w])
        await model.load()
        model.select(date: date(2026, 5, 15))
        XCTAssertNil(model.scheduleSaveError)

        sched.shouldThrow = true
        await model.assign(date: date(2026, 5, 15), workout: model.savedWorkouts[0])
        XCTAssertEqual(model.scheduleSheetDate, date(2026, 5, 15), "sheet must stay open on failure")
        XCTAssertNotNil(model.scheduleSaveError)
        XCTAssertEqual(model.schedule[15]?.state, .empty, "no phantom success in the grid")
        XCTAssertEqual(model.summary.planned, 0)

        sched.shouldThrow = false
        await model.assign(date: date(2026, 5, 15), workout: model.savedWorkouts[0])
        XCTAssertNil(model.scheduleSheetDate, "successful retry closes the sheet")
        XCTAssertNil(model.scheduleSaveError)
        XCTAssertEqual(model.schedule[15]?.state, .plan)
    }

    func testReopeningSheetClearsPreviousError() async {
        let (model, sched) = makeModel(plans: [:], workouts: [])
        await model.load()
        model.select(date: date(2026, 5, 15))
        sched.shouldThrow = true
        await model.assignRestDay(date(2026, 5, 15))
        XCTAssertNotNil(model.scheduleSaveError)
        model.scheduleSheetDate = nil            // user cancels
        sched.shouldThrow = false
        model.select(date: date(2026, 5, 16))    // fresh sheet
        XCTAssertNil(model.scheduleSaveError)
    }

    // MARK: - Month boundary (BAK-210)
    // now = 2026-05-28, so the 7-day agenda window is May 28-31 + Jun 1-3.

    func testAgendaEntriesCarryActualDatesAcrossMonthBoundary() async {
        let (model, _) = makeModel(plans: [:], workouts: [])
        await model.load()
        let expected = (0..<7).map {
            cal().date(byAdding: .day, value: $0, to: date(2026, 5, 28))!
        }
        XCTAssertEqual(model.agenda.map(\.date), expected)
        XCTAssertEqual(model.agenda.map(\.day), [28, 29, 30, 31, 1, 2, 3])
    }

    func testSelectNextMonthAgendaDayOpensSheetForThatDate() async {
        let (model, _) = makeModel(plans: [:], workouts: [])
        await model.load()
        model.select(date: date(2026, 6, 2))
        XCTAssertEqual(model.scheduleSheetDate, date(2026, 6, 2),
                       "Sheet must open for the actual June date, not June's day number in May")
        XCTAssertEqual(model.sheetEyebrow(for: date(2026, 6, 2)), "JUN 2 · 2026")
    }

    func testAssignOnNextMonthAgendaDayWritesToActualDate() async {
        let w = workout("Arms")
        let (model, sched) = makeModel(plans: [:], workouts: [w])
        await model.load()
        model.scheduleSheetDate = date(2026, 6, 2)
        await model.assign(date: date(2026, 6, 2), workout: model.savedWorkouts[0])
        XCTAssertEqual(sched.lastSetPlanDate, date(2026, 6, 2),
                       "The write must target June 2, not May 2")
        XCTAssertEqual(model.scheduleByDate[date(2026, 6, 2)]?.state, .plan)
        XCTAssertEqual(model.scheduleByDate[date(2026, 6, 2)]?.workoutName, "Arms")
        // The May grid and THIS MONTH summary must be untouched.
        XCTAssertEqual(model.schedule[2]?.state, .empty)
        XCTAssertEqual(model.summary.planned, 0)
        XCTAssertNil(model.scheduleSheetDate)
        // The agenda row for Jun 2 reflects the assignment.
        XCTAssertEqual(model.agenda.first { $0.date == date(2026, 6, 2) }?.name, "Arms")
    }
}
