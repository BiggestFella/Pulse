import XCTest
@testable import Pulse

// BAK-238 — display projection of the watch's live HealthKit session. The
// watch target has no test bundle, so the shared pure type is covered here.
final class WorkoutHealthMetricsTests: XCTestCase {

    func testEmptyMetricsHaveNoReadingsAndNoLabels() {
        let m = WorkoutHealthMetrics()
        XCTAssertFalse(m.hasReadings)
        XCTAssertNil(m.heartRateLabel)
        XCTAssertNil(m.caloriesLabel)
    }

    func testLabelsRoundToWholeNumbers() {
        let m = WorkoutHealthMetrics(heartRateBPM: 127.6, activeCalories: 213.4)
        XCTAssertTrue(m.hasReadings)
        XCTAssertEqual(m.heartRateLabel, "128")
        XCTAssertEqual(m.caloriesLabel, "213")
    }

    func testSingleReadingCountsAsReadings() {
        XCTAssertTrue(WorkoutHealthMetrics(heartRateBPM: 90).hasReadings)
        XCTAssertTrue(WorkoutHealthMetrics(activeCalories: 12).hasReadings)
    }

    // HealthKit delivers HR and energy in independent batches — a batch
    // missing one metric must keep the last known value, not blank it.
    func testMergeKeepsLastKnownValueForAbsentMetric() {
        var m = WorkoutHealthMetrics()
        m.merge(heartRateBPM: 120, activeCalories: nil)
        XCTAssertEqual(m.heartRateBPM, 120)
        XCTAssertNil(m.activeCalories)

        m.merge(heartRateBPM: nil, activeCalories: 55)
        XCTAssertEqual(m.heartRateBPM, 120)     // untouched by calorie batch
        XCTAssertEqual(m.activeCalories, 55)

        m.merge(heartRateBPM: 131, activeCalories: nil)
        XCTAssertEqual(m.heartRateBPM, 131)
        XCTAssertEqual(m.activeCalories, 55)    // untouched by HR batch
    }

    // The watch starts its HKWorkoutSession while the snapshot mirrors a
    // running session and ends it on summary/idle — the decision lives on the
    // shared snapshot so it is testable here.
    func testMirrorsRunningSessionPerPhase() {
        var s = WorkoutSyncSnapshot.idle
        XCTAssertFalse(s.mirrorsRunningSession)

        s.isActive = true
        s.phase = .active
        XCTAssertTrue(s.mirrorsRunningSession)
        s.phase = .rest
        XCTAssertTrue(s.mirrorsRunningSession)
        s.phase = .summary
        XCTAssertFalse(s.mirrorsRunningSession)     // finished → end + save

        s.phase = .active
        s.isActive = false
        XCTAssertFalse(s.mirrorsRunningSession)     // inactive never runs
    }
}
