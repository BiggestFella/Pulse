import XCTest
@testable import Pulse

@MainActor
final class BufferedSessionWriterTests: XCTestCase {
    private func session() -> WorkoutSession {
        WorkoutSession(workoutID: UUID(), startedAt: .now, endedAt: .now, sets: [])
    }
    private func makeStore() -> PendingSessionStore {
        PendingSessionStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString))
    }

    func testSuccessLeavesNothingBuffered() async throws {
        let inner = MockSessionWriter()
        let store = makeStore()
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: true))
        try await w.save(session())
        XCTAssertEqual(inner.saved.count, 1)
        XCTAssertTrue(store.isEmpty)          // persisted, then removed on success
    }

    func testFailureKeepsBufferedAndRethrows() async {
        let inner = MockSessionWriter(); inner.failAlways = URLError(.notConnectedToInternet)
        let store = makeStore()
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: false))
        do { try await w.save(session()); XCTFail("expected throw") }
        catch { /* expected */ }
        XCTAssertEqual(store.pendingCount, 1)  // not lost
    }

    func testFlushDrainsWhenWriterRecovers() async throws {
        let inner = MockSessionWriter(); inner.failAlways = URLError(.networkConnectionLost)
        let store = makeStore()
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: false))
        _ = try? await w.save(session())
        XCTAssertEqual(store.pendingCount, 1)
        inner.failAlways = nil                 // connectivity restored
        await w.flushPending()
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(inner.saved.count, 1)
    }

    func testBecameReachableTriggersFlush() async throws {
        let inner = MockSessionWriter(); inner.failAlways = URLError(.notConnectedToInternet)
        let store = makeStore()
        let monitor = MockConnectivityMonitor(isOnline: false)
        let w = BufferedSessionWriter(wrapping: inner, store: store, monitor: monitor)
        _ = try? await w.save(session())
        XCTAssertEqual(store.pendingCount, 1)
        inner.failAlways = nil
        monitor.simulateOnline()               // fires onBecameReachable → flush Task
        // Let the detached flush Task run to completion.
        for _ in 0..<10 where !store.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(store.isEmpty)
        _ = w   // keep the writer alive for the duration of the test
    }

    // BAK-67 — a hard (non-offline) flush failure must NOT be silent. BAK-214
    // goes further: the entry is quarantined (kept, separately persisted) rather
    // than left at the head of the queue where it blocks everything behind it.
    func testFlushRecordsHardErrorAndQuarantines() async {
        let inner = MockSessionWriter(); inner.failAlways = HardError()   // not a URLError → hard
        let store = makeStore()
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: true))
        _ = try? await w.save(session())
        XCTAssertEqual(store.pendingCount, 1)
        await w.flushPending()
        XCTAssertEqual(store.pendingCount, 0)      // out of the queue…
        XCTAssertEqual(store.quarantinedCount, 1)  // …but kept, not lost
        XCTAssertNotNil(w.lastFlushError)          // and no longer silent
    }

    // BAK-214 — one poisoned entry must not block the sessions queued behind it:
    // the flush continues past a hard failure and drains the rest.
    func testPoisonedEntryDoesNotBlockRestOfQueue() async {
        let inner = SelectiveFailWriter()
        let store = makeStore()
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: true))
        let poisoned = session(), behindA = session(), behindB = session()
        inner.failIDs = [poisoned.id]              // permanent hard error (e.g. FK violation)
        store.enqueue(poisoned); store.enqueue(behindA); store.enqueue(behindB)
        await w.flushPending()
        XCTAssertEqual(Set(inner.saved.map(\.id)), [behindA.id, behindB.id])
        XCTAssertEqual(store.pendingCount, 0)
        XCTAssertEqual(store.quarantined.map(\.id), [poisoned.id])
        XCTAssertNotNil(w.lastFlushError)
    }

    // BAK-214 — a quarantined entry survives relaunch (persisted separately) and
    // is NOT retried by the automatic flush, only by an explicit user retry.
    func testQuarantinePersistsAndOnlyManualRetryRequeues() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let inner = MockSessionWriter(); inner.failAlways = HardError()
        let store = PendingSessionStore(directory: dir)
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: true))
        let s = session()
        _ = try? await w.save(s)
        await w.flushPending()
        XCTAssertEqual(store.quarantinedCount, 1)

        // Relaunch: the quarantine reloads from disk.
        let reloaded = PendingSessionStore(directory: dir)
        XCTAssertEqual(reloaded.quarantinedCount, 1)
        XCTAssertEqual(reloaded.quarantined.first?.id, s.id)

        // Automatic flush leaves the quarantine alone even once the writer recovers…
        inner.failAlways = nil
        await w.flushPending()
        XCTAssertEqual(store.quarantinedCount, 1)
        XCTAssertEqual(inner.saved.count, 0)
        // …the user's manual retry requeues and drains it.
        await w.retryQuarantined()
        XCTAssertEqual(store.quarantinedCount, 0)
        XCTAssertEqual(inner.saved.map(\.id), [s.id])
        XCTAssertNil(w.lastFlushError)
    }

    // A transient offline failure stays quiet — it retries on reconnect and is not
    // a "stuck" condition worth surfacing.
    func testFlushStaysQuietWhenOffline() async {
        let inner = MockSessionWriter(); inner.failAlways = URLError(.notConnectedToInternet)
        let store = makeStore()
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: false))
        _ = try? await w.save(session())
        await w.flushPending()
        XCTAssertEqual(store.pendingCount, 1)
        XCTAssertNil(w.lastFlushError)            // offline is not a hard error
    }

    // Once the writer recovers, a successful manual retry drains the quarantine
    // and clears the recorded error (the buffer is healthy again).
    func testRetrySuccessClearsPriorError() async {
        let inner = MockSessionWriter(); inner.failAlways = HardError()
        let store = makeStore()
        let w = BufferedSessionWriter(wrapping: inner, store: store,
                                      monitor: MockConnectivityMonitor(isOnline: true))
        _ = try? await w.save(session())
        await w.flushPending()
        XCTAssertNotNil(w.lastFlushError)
        inner.failAlways = nil                    // writer recovers
        await w.retryQuarantined()
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(store.quarantinedCount, 0)
        XCTAssertNil(w.lastFlushError)            // cleared once the quarantine drains
    }

    private struct HardError: Error {}

    /// Fails permanently for a chosen set of session ids — the "poisoned entry"
    /// (e.g. FK violation after its workout was deleted) of BAK-214.
    private final class SelectiveFailWriter: SessionWriter {
        private(set) var saved: [WorkoutSession] = []
        var failIDs: Set<WorkoutSession.ID> = []
        func save(_ session: WorkoutSession) async throws {
            if failIDs.contains(session.id) { throw HardError() }
            saved.append(session)
        }
    }
}
