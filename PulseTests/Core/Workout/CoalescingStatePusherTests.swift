import XCTest
@testable import Pulse

// BAK-229 — Live Activity updates go through one serial latest-wins drain
// instead of unordered per-change tasks. These tests pin the drain contract:
// pushes never interleave, a burst collapses to the newest state, and a
// cancelled buffer never applies.
@MainActor
final class CoalescingStatePusherTests: XCTestCase {

    /// Records applied values; reference type so the pusher's closure and the
    /// test observe the same log.
    @MainActor
    private final class Recorder {
        var applied: [Int] = []
    }

    /// Suspends the pusher's apply mid-flight until the test releases it, so a
    /// test can deterministically push *while* an apply is in progress.
    @MainActor
    private final class GatedApply {
        private(set) var applied: [Int] = []
        private(set) var startedCount = 0
        private var gates: [CheckedContinuation<Void, Never>] = []

        func apply(_ value: Int) async {
            startedCount += 1
            await withCheckedContinuation { gates.append($0) }
            applied.append(value)
        }

        func releaseNext() {
            guard !gates.isEmpty else { return }
            gates.removeFirst().resume()
        }
    }

    /// Let the pusher's main-actor drain task make progress.
    private func settle(_ yields: Int = 25) async {
        for _ in 0..<yields { await Task.yield() }
    }

    // A synchronous burst (one engine transition fires several onChange pushes)
    // applies only the LATEST state — never an interleaved stale one.
    func testSynchronousBurstAppliesOnlyLatestState() async {
        let recorder = Recorder()
        let pusher = CoalescingStatePusher<Int> { recorder.applied.append($0) }
        pusher.push(1)
        pusher.push(2)
        pusher.push(3)
        await settle()
        XCTAssertEqual(recorder.applied, [3])
    }

    // Fully-drained sequential pushes all apply, in order.
    func testSequentialPushesApplyInOrder() async {
        let recorder = Recorder()
        let pusher = CoalescingStatePusher<Int> { recorder.applied.append($0) }
        pusher.push(1)
        await settle()
        pusher.push(2)
        await settle()
        XCTAssertEqual(recorder.applied, [1, 2])
    }

    // Pushes arriving while an apply is suspended are buffered behind it and
    // coalesce — the in-flight apply finishes first, then only the newest
    // buffered state applies (the intermediate one is skipped).
    func testPushWhileApplyInFlightCoalescesToLatest() async {
        let gate = GatedApply()
        let pusher = CoalescingStatePusher<Int> { await gate.apply($0) }

        pusher.push(1)
        await settle()                        // drain starts, suspends inside apply(1)
        XCTAssertEqual(gate.startedCount, 1)

        pusher.push(2)                        // buffered behind the in-flight apply
        pusher.push(3)                        // overwrites 2 — latest wins
        XCTAssertEqual(gate.startedCount, 1)  // no second concurrent drain

        gate.releaseNext()                    // finish apply(1)
        await settle()                        // drain picks up 3, suspends
        XCTAssertEqual(gate.startedCount, 2)
        gate.releaseNext()                    // finish apply(3)
        await settle()

        XCTAssertEqual(gate.applied, [1, 3])  // 2 never applied; order preserved
    }

    // cancelPending drops a buffered state (end() must not race a stale update).
    func testCancelPendingDropsBufferedState() async {
        let gate = GatedApply()
        let pusher = CoalescingStatePusher<Int> { await gate.apply($0) }

        pusher.push(1)
        await settle()                        // suspended inside apply(1)
        pusher.push(2)                        // buffered
        pusher.cancelPending()                // dropped before it can apply
        gate.releaseNext()
        await settle()

        XCTAssertEqual(gate.applied, [1])
        XCTAssertEqual(gate.startedCount, 1)  // apply(2) never started
    }
}
