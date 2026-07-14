import XCTest
@testable import Pulse

// BAK-237 — the rest-end local notification (cues a locked/backgrounded phone)
// is scheduled/rescheduled/cancelled through the `RestEndNotificationScheduling`
// seam, exercised here with the recording mock so the real notification center
// is never touched. Main-actor bound because `ActiveWorkoutModel` is
// `@MainActor` (BAK-208).
@MainActor
final class RestEndNotificationTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_000)

    /// Builds a started model wired to a recording mock scheduler. `sound`
    /// toggles the cue-gating flag (notifications are cues too).
    private func make(sound: Bool = true) -> (ActiveWorkoutModel, MockRestEndNotificationScheduler) {
        let notifier = MockRestEndNotificationScheduler()
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: MockHistoryRepository(),
            sessionWriter: MockSessionWriter(),
            restNotifier: notifier,
            soundOnRestEnd: sound)
        m.startWorkout(ActiveWorkoutSample.workout)
        m.beginSets()
        return (m, notifier)
    }

    /// Drives the model into rest at `base` (step 0 bench warmup → rest).
    private func enterRest(_ m: ActiveWorkoutModel) {
        m.logSet(reps: 15, weight: 40, now: base)
        XCTAssertEqual(m.phase, .rest)
    }

    // Entering rest schedules exactly one notification at restEndsAt (base + 90s
    // default rest).
    func testStartRestSchedulesNotificationAtRestEnd() {
        let (m, notifier) = make()
        enterRest(m)
        XCTAssertEqual(notifier.calls, [.schedule(base.addingTimeInterval(90))])
    }

    // +30s mid-rest replaces the pending notification with the pushed-back end.
    func testAdjustRestReschedulesAtNewEnd() {
        let (m, notifier) = make()
        enterRest(m)                                        // ends at base + 90
        m.adjustRest(30, now: base.addingTimeInterval(30))  // remaining 60 → 90
        XCTAssertEqual(notifier.lastScheduledEnd, base.addingTimeInterval(120))
        XCTAssertEqual(notifier.scheduleCount, 2)           // initial + reschedule
        XCTAssertEqual(notifier.cancelCount, 0)
    }

    // Natural finish in the foreground cancels the pending notification — the
    // in-app chime already played, so no banner should follow.
    func testNaturalRestEndCancelsPendingNotification() {
        let (m, notifier) = make()
        enterRest(m)
        _ = m.tick(now: base.addingTimeInterval(90))   // remaining 0 → afterRest
        XCTAssertEqual(m.phase, .active)
        XCTAssertEqual(notifier.calls.last, .cancel)
        XCTAssertEqual(notifier.cancelCount, 1)
    }

    // "Skip rest" cancels the pending notification (nothing left to announce).
    func testSkipRestCancelsPendingNotification() {
        let (m, notifier) = make()
        enterRest(m)
        m.afterRest(now: base.addingTimeInterval(30))  // remaining 60 > 0 → skip
        XCTAssertEqual(notifier.calls.last, .cancel)
        XCTAssertEqual(notifier.scheduleCount, 1)      // only the initial schedule
    }

    // Abandoning the session mid-rest (back button / save success) must not
    // leave a "Rest over" banner to fire after the workout is gone.
    func testEndWorkoutCancelsPendingNotification() {
        let (m, notifier) = make()
        enterRest(m)
        XCTAssertEqual(notifier.cancelCount, 0)
        m.endWorkout()
        XCTAssertEqual(notifier.calls.last, .cancel)
    }

    // Sound off: no cues at all (BAK-230 contract) — no notification is ever
    // scheduled, and rest still advances normally.
    func testSoundOffSchedulesNoNotification() {
        let (m, notifier) = make(sound: false)
        enterRest(m)
        m.adjustRest(30, now: base.addingTimeInterval(30))
        _ = m.tick(now: base.addingTimeInterval(120))  // natural end
        XCTAssertEqual(m.phase, .active)               // rest still advanced
        XCTAssertEqual(notifier.scheduleCount, 0)      // nothing ever pending
    }
}
