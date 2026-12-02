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

    func testAccountChangesHideQueuesAndStopAnInFlightReplay() async throws {
        let alice = UUID(), bob = UUID()
        var signedIn: UUID? = alice
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PendingSessionStore(directory: dir, account: { signedIn })
        let first = session(), second = session(), quarantined = session()
        store.enqueue(first)
        store.enqueue(second)
        store.enqueue(quarantined)
        store.quarantine(id: quarantined.id)
        let remote = MockSessionWriter()
        remote.onSave = { _ in signedIn = bob }
        let writer = BufferedSessionWriter(wrapping: remote, store: store,
                                           monitor: MockConnectivityMonitor(isOnline: true))
        await writer.flushPending()
        XCTAssertEqual(remote.saved.map(\.id), [first.id])
        XCTAssertEqual(store.pendingCount, 0)
        XCTAssertEqual(store.quarantinedCount, 0)
        await writer.retryQuarantined()
        XCTAssertEqual(remote.saved.count, 1)
        signedIn = nil
        do { try await writer.save(session()); XCTFail("Signed-out save must require sign-in") }
        catch { }
        XCTAssertTrue(store.all().isEmpty)
        signedIn = alice
        XCTAssertTrue(store.all().contains { $0.id == second.id })
        XCTAssertEqual(store.quarantined.map(\.id), [quarantined.id])
        XCTAssertEqual(PendingSessionStore(directory: dir, account: { alice }).all(), store.all())
    }

    func testReplayRefusesAChangedServerPrincipal() async {
        let alice = UUID(), bob = UUID()
        let store = PendingSessionStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString), account: { alice })
        let writer = BufferedSessionWriter(wrapping: PrincipalCheckingWriter(authenticatedID: bob),
            store: store, monitor: MockConnectivityMonitor(isOnline: true))
        let saved = session()
        store.enqueue(saved)
        await writer.flushPending()
        XCTAssertEqual(store.all().map(\.id), [saved.id])
        XCTAssertTrue(store.quarantined.isEmpty)
    }

    private struct PrincipalCheckingWriter: SessionWriter {
        let authenticatedID: UUID
        func save(_ session: WorkoutSession) async throws {
            try BufferedSessionAccount.validate(authenticatedID)
        }
    }

    func testLegacyOwnershipProofIsDiscardedOnSignOut() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = PendingSessionStore(directory: dir)
        let saved = session()
        legacy.enqueue(saved)
        let alice = UUID()
        var signedIn: UUID? = alice
        let scoped = PendingSessionStore(directory: dir, account: { signedIn }, ownsLegacySession: { _, _ in
            signedIn = nil
            return true
        })
        await scoped.migrateLegacySessions()
        signedIn = alice
        XCTAssertTrue(scoped.isEmpty)
        XCTAssertEqual(PendingSessionStore(directory: dir).all().map(\.id), [saved.id])
    }

    func testLegacySessionsMigrateOnlyWithProofAndRetainQuarantine() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = PendingSessionStore(directory: dir)
        let owned = session(), unknown = session(), bad = session()
        legacy.enqueue(owned)
        legacy.enqueue(unknown)
        legacy.enqueue(bad)
        legacy.quarantine(id: bad.id)
        let alice = UUID(), bob = UUID()
        var signedIn: UUID? = alice
        let scoped = PendingSessionStore(directory: dir, account: { signedIn },
            ownsLegacySession: { candidate, owner in
                owner == alice && [owned.id, bad.id].contains(candidate.id)
            })
        XCTAssertTrue(scoped.isEmpty)
        await scoped.migrateLegacySessions()
        XCTAssertEqual(scoped.all().map(\.id), [owned.id])
        XCTAssertEqual(scoped.quarantined.map(\.id), [bad.id])
        scoped.remove(id: owned.id)
        await scoped.migrateLegacySessions()
        XCTAssertTrue(scoped.isEmpty)
        signedIn = bob
        await scoped.migrateLegacySessions()
        XCTAssertTrue(scoped.isEmpty)
        XCTAssertTrue(scoped.quarantined.isEmpty)
        XCTAssertEqual(PendingSessionStore(directory: dir).all().map(\.id), [unknown.id])
    }

    func testOfflineSaveCannotAcknowledgeAnUnwritableQueue() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: path)
        let remote = MockSessionWriter()
        remote.failAlways = URLError(.notConnectedToInternet)
        let writer = BufferedSessionWriter(wrapping: remote, store: PendingSessionStore(directory: path),
                                           monitor: MockConnectivityMonitor(isOnline: false))
        do { try await writer.save(session()); XCTFail("No durable queue was available") }
        catch { XCTAssertFalse(SaveClassification.isOffline(error)) }
        XCTAssertEqual(remote.attempts, 0)
    }

    func testFinishAndSimultaneousFlushSendTheSessionOnce() async throws {
        let remote = PausedWriter()
        let store = makeStore()
        let writer = BufferedSessionWriter(wrapping: remote, store: store,
                                           monitor: MockConnectivityMonitor(isOnline: true))
        let saved = session()
        let first = Task { try await writer.save(saved) }
        while remote.waiters.isEmpty { await Task.yield() }
        let flush = Task { await writer.flushPending() }
        try await Task.sleep(nanoseconds: 50_000_000)
        let waiters = remote.waiters
        for waiter in waiters { waiter.resume() }
        try await first.value
        await flush.value
        XCTAssertEqual(remote.waiters.count, 1)
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(store.quarantinedCount, 0)
    }

    func testFlushSkipsLaterRecordAlreadySavedWhileFirstWasSuspended() async throws {
        let a = session(), b = session()
        let remote = DelayOneWriter(delayed: a.id)
        let store = makeStore()
        store.enqueue(a)
        store.enqueue(b)
        let writer = BufferedSessionWriter(wrapping: remote, store: store,
                                           monitor: MockConnectivityMonitor(isOnline: true))
        let flush = Task { await writer.flushPending() }
        while remote.firstWaiter == nil { await Task.yield() }
        try await writer.save(b)
        remote.firstWaiter?.resume()
        await flush.value
        XCTAssertEqual(remote.attempted, [a.id, b.id])
        XCTAssertTrue(store.isEmpty)
    }

    private final class DelayOneWriter: SessionWriter {
        let delayed: UUID
        var firstWaiter: CheckedContinuation<Void, Never>?
        var attempted: [UUID] = []
        init(delayed: UUID) { self.delayed = delayed }
        func save(_ session: WorkoutSession) async throws {
            attempted.append(session.id)
            if session.id == delayed { await withCheckedContinuation { firstWaiter = $0 } }
        }
    }

    private final class PausedWriter: SessionWriter {
        var waiters: [CheckedContinuation<Void, Never>] = []
        func save(_ session: WorkoutSession) async throws {
            await withCheckedContinuation { waiters.append($0) }
        }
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
