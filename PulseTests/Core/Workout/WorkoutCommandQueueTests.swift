import XCTest
@testable import Pulse

// BAK-238 — offline set logging: the watch queues commands while the phone is
// unreachable and replays them on reconnect. The queue is a shared pure type
// (the watch target has no test bundle), so its ordering/eviction/staleness
// rules are covered here.
final class WorkoutCommandQueueTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testDrainReturnsCommandsInFIFOOrderAndEmptiesQueue() {
        var q = WorkoutCommandQueue()
        q.enqueue(.logSet, now: t0)
        q.enqueue(.skipRest, now: t0.addingTimeInterval(5))
        q.enqueue(.adjustRest(delta: 15), now: t0.addingTimeInterval(9))

        XCTAssertEqual(q.drain(now: t0.addingTimeInterval(10)),
                       [.logSet, .skipRest, .adjustRest(delta: 15)])
        XCTAssertTrue(q.isEmpty)
        XCTAssertEqual(q.drain(now: t0.addingTimeInterval(11)), [])
    }

    // A stale logSet from an abandoned session must not fire into a later one
    // — entries beyond maxAge are dropped at drain, fresh ones kept.
    func testDrainDropsEntriesOlderThanMaxAge() {
        var q = WorkoutCommandQueue(maxAge: 600)
        q.enqueue(.logSet, now: t0)                                // stale
        q.enqueue(.skipSet, now: t0.addingTimeInterval(500))       // fresh

        XCTAssertEqual(q.drain(now: t0.addingTimeInterval(700)), [.skipSet])
        XCTAssertTrue(q.isEmpty)
    }

    // A long disconnection can't build an unbounded tap backlog — the oldest
    // entries are evicted first, keeping the most recent maxCount.
    func testEnqueueEvictsOldestBeyondMaxCount() {
        var q = WorkoutCommandQueue(maxCount: 3)
        q.enqueue(.logSet, now: t0)
        q.enqueue(.skipSet, now: t0.addingTimeInterval(1))
        q.enqueue(.skipRest, now: t0.addingTimeInterval(2))
        q.enqueue(.nextSet, now: t0.addingTimeInterval(3))

        XCTAssertEqual(q.drain(now: t0.addingTimeInterval(4)),
                       [.skipSet, .skipRest, .nextSet])
    }

    func testFreshQueueIsEmpty() {
        XCTAssertTrue(WorkoutCommandQueue().isEmpty)
    }
}
