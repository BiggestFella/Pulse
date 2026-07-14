import XCTest
@testable import Pulse

// BAK-234 — RestClock is the single home for the rest-ring math + mm:ss label
// that was previously duplicated across WorkoutActivityAttributes,
// WorkoutSyncSnapshot, RestView, and WatchRestView.
final class RestClockTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: fraction

    func testFractionMidwayThroughRest() {
        let end = t0.addingTimeInterval(45)
        XCTAssertEqual(RestClock.fraction(endsAt: end, total: 90, now: t0), 0.5, accuracy: 0.001)
    }

    func testFractionClampsToZeroWhenElapsed() {
        let end = t0.addingTimeInterval(-5)   // already past
        XCTAssertEqual(RestClock.fraction(endsAt: end, total: 90, now: t0), 0, accuracy: 0.001)
    }

    func testFractionClampsToOneWhenOverfull() {
        let end = t0.addingTimeInterval(120)  // +30 adjustment beyond the base
        XCTAssertEqual(RestClock.fraction(endsAt: end, total: 90, now: t0), 1, accuracy: 0.001)
    }

    func testFractionIsZeroWithoutRest() {
        XCTAssertEqual(RestClock.fraction(endsAt: nil, total: 90, now: t0), 0, accuracy: 0.001)
        XCTAssertEqual(RestClock.fraction(endsAt: t0.addingTimeInterval(45), total: 0, now: t0),
                       0, accuracy: 0.001)     // guards divide-by-zero
    }

    // MARK: remaining

    func testRemainingCountsDownAndClampsAtZero() {
        let end = t0.addingTimeInterval(90)
        XCTAssertEqual(RestClock.remaining(endsAt: end, now: t0), 90, accuracy: 0.001)
        XCTAssertEqual(RestClock.remaining(endsAt: end, now: t0.addingTimeInterval(100)),
                       0, accuracy: 0.001)
        XCTAssertEqual(RestClock.remaining(endsAt: nil, now: t0), 0, accuracy: 0.001)
    }

    // MARK: timeString

    func testTimeStringFormatsMinutesAndPaddedSeconds() {
        XCTAssertEqual(RestClock.timeString(90), "1:30")
        XCTAssertEqual(RestClock.timeString(61), "1:01")
        XCTAssertEqual(RestClock.timeString(0), "0:00")
        XCTAssertEqual(RestClock.timeString(600), "10:00")
        XCTAssertEqual(RestClock.timeString(59.6), "1:00")   // rounds, not truncates
    }
}
