import XCTest
@testable import Pulse

/// Coverage for durable in-progress-session persistence + resume (BAK-265): the
/// file-backed store round-trips/version-guards/discards corruption, and the
/// engine snapshots itself on every transition, clears on teardown, and
/// rehydrates from a snapshot.
@MainActor
final class ActiveSessionPersistenceTests: XCTestCase {

    // MARK: - helpers

    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// A spy conforming to the persistence seam so the model tests can assert
    /// *when* the engine saves/clears without touching the disk.
    private final class Spy: ActiveSessionPersisting {
        private(set) var saved: ActiveSessionSnapshot?
        private(set) var saveCount = 0
        private(set) var clearCount = 0
        func save(_ snapshot: ActiveSessionSnapshot) { saved = snapshot; saveCount += 1 }
        func load() -> ActiveSessionSnapshot? { saved }
        func clear() { clearCount += 1; saved = nil }
    }

    private func model(store: ActiveSessionPersisting) -> ActiveWorkoutModel {
        ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                           historyRepo: MockHistoryRepository(),
                           sessionWriter: MockSessionWriter(),
                           store: store)
    }

    private func loggedSnapshot() -> ActiveSessionSnapshot {
        let m = model(store: NoopActiveSessionStore())
        m.startWorkout(ActiveWorkoutSample.workout)
        m.beginSets()
        m.logSet(reps: 10, weight: 100)
        return m.snapshot
    }

    // MARK: - FileActiveSessionStore

    func testSaveAndLoadRoundTrips() {
        let dir = tempDir()
        let snap = loggedSnapshot()
        FileActiveSessionStore(directory: dir).save(snap)
        // A fresh instance at the same dir == app relaunch: it reloads.
        let reloaded = FileActiveSessionStore(directory: dir).load()
        XCTAssertEqual(reloaded?.workout.id, snap.workout.id)
        XCTAssertEqual(reloaded?.stepIdx, snap.stepIdx)
        XCTAssertEqual(reloaded?.phase, snap.phase)
        XCTAssertEqual(reloaded?.loggedSets.count, snap.loggedSets.count)
        XCTAssertEqual(reloaded?.doneSteps, snap.doneSteps)
    }

    func testScopedSnapshotOnlyResumesAndSavesForItsOriginatingAccount() async throws {
        let dir = tempDir(), alice = UUID(), bob = UUID()
        var signedIn: UUID? = alice
        let store = FileActiveSessionStore(directory: dir, account: { signedIn })
        let active = model(store: store)
        active.startWorkout(ActiveWorkoutSample.workout)
        active.beginSets()
        active.logSet(reps: 8, weight: 42)
        let aliceSnapshot = try XCTUnwrap(store.load())
        signedIn = bob
        XCTAssertNil(store.load())
        active.finishEarly()
        await active.finishAndSave()
        guard case .failed = active.saveState else { return XCTFail("Another account saved the session") }
        let other = model(store: store)
        other.restore(from: aliceSnapshot)
        XCTAssertFalse(other.isActive)
        signedIn = nil
        XCTAssertNil(store.load())
        signedIn = alice
        XCTAssertEqual(store.load()?.loggedSets, aliceSnapshot.loggedSets)
    }

    func testLegacyResumeWaitsForVerifiedWorkoutOwnership() async throws {
        let dir = tempDir(), alice = UUID(), bob = UUID()
        let old = FileActiveSessionStore(directory: dir)
        let original = loggedSnapshot()
        old.save(original)
        var signedIn: UUID? = bob
        let store = FileActiveSessionStore(directory: dir, account: { signedIn },
            ownsLegacyWorkout: { workout, owner in workout == original.workout.id && owner == alice })
        await store.migrateLegacySnapshot()
        XCTAssertNil(store.load())
        XCTAssertNotNil(old.load())
        signedIn = alice
        await store.migrateLegacySnapshot()
        XCTAssertEqual(store.load()?.loggedSets, original.loggedSets)
        XCTAssertNil(old.load())
        signedIn = bob
        XCTAssertNil(store.load())
    }

    func testInterruptedFinishRestoresExactLockedShortenedReceipt() async throws {
        let store = FileActiveSessionStore(directory: tempDir())
        let failing = MockSessionWriter()
        failing.failOnce = RepositoryError.forced
        func make(_ writer: MockSessionWriter) -> ActiveWorkoutModel {
            ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(), historyRepo: MockHistoryRepository(),
                               sessionWriter: writer, store: store)
        }
        let first = make(failing)
        first.startWorkout(ActiveWorkoutSample.workout)
        first.beginSets()
        first.logSet(reps: 8, weight: 42)
        first.finishEarly()
        let end = first.startedAt.addingTimeInterval(60)
        await first.finishAndSave(now: end, countShortenedSession: true)
        let snapshot = try XCTUnwrap(store.load())
        let expected = try XCTUnwrap(snapshot.finishingSession)
        XCTAssertEqual(expected.endedAt, end)
        XCTAssertEqual(expected.countsTowardRotation, true)
        var remote = expected
        remote.sets = []
        XCTAssertFalse(snapshot.wasAccepted(as: remote))
        remote.sets = expected.sets
        remote.sets[0].weight += 5  // the committed result was corrected on another device
        XCTAssertTrue(snapshot.wasAccepted(as: remote))
        let writer = MockSessionWriter()
        let restored = make(writer)
        restored.restore(from: snapshot)
        guard case .failed = restored.saveState else { return XCTFail("Finalized work must resume locked") }
        restored.resumeOutstanding()
        XCTAssertEqual(restored.phase, .summary)
        var changed = try XCTUnwrap(expected.sets.first)
        changed.weight = 800
        restored.correctSet(changed, exercise: first.workout.exercises[0].exercise)
        XCTAssertEqual(restored.performedSets, expected.sets)
        await restored.finishAndSave(now: end.addingTimeInterval(86_400), countShortenedSession: false)
        XCTAssertEqual(writer.saved, [expected])
        XCTAssertNil(store.load())
    }

    func testLegacySummaryUsesImmutableSetIDsForLocalAndRemoteAcknowledgement() async throws {
        var old = loggedSnapshot()
        old.sessionID = nil
        old.phase = .summary
        let first = try XCTUnwrap(old.loggedSets.values.first)
        var second = first
        second.id = UUID()
        second.order = first.order + 1
        old.loggedSets[1] = second
        let store = MockStore(seeded: false)
        let repository = InMemorySessionRepository(store: store)
        let receipt = WorkoutSession(workoutID: old.workout.id, startedAt: old.startedAt, endedAt: .now,
                                     sets: [first, second])
        var partial = receipt
        partial.sets = [first]
        store.sessions = [partial]
        let incomplete = await old.receiptRecovery(in: repository, buffered: [partial])
        XCTAssertEqual(incomplete, .finishMissingSets(receipt))
        var corrected = receipt
        corrected.sets[0].reps += 2
        store.sessions = [corrected]
        let found = await old.receiptRecovery(in: repository, buffered: [])
        XCTAssertEqual(found, .accepted)
        store.sessions = []
        let local = await old.receiptRecovery(in: repository, buffered: [corrected])
        XCTAssertEqual(local, .accepted)
        store.forceError = true
        let offline = await old.receiptRecovery(in: repository, buffered: [])
        XCTAssertEqual(offline, .awaitingVerification)
        let locallyVerified = await old.receiptRecovery(in: repository, buffered: [corrected])
        XCTAssertEqual(locallyVerified, .accepted)
        old.loggedSets = [:]
        let opaque = await old.receiptRecovery(in: repository, buffered: [corrected])
        XCTAssertEqual(opaque, .resumable)
    }

    func testStartingAnotherWorkoutPreservesUnverifiedLegacyReceiptAcrossRelaunch() async throws {
        let dir = tempDir(), alice = UUID(), bob = UUID()
        var signedIn: UUID? = alice
        let store = FileActiveSessionStore(directory: dir, account: { signedIn })
        var legacy = loggedSnapshot()
        legacy.phase = .summary
        legacy.sessionID = nil
        legacy.ownerID = alice
        store.save(legacy)
        let fresh = model(store: store)
        fresh.startWorkout(ActiveWorkoutSample.workout)
        let current = try XCTUnwrap(store.load())
        XCTAssertNotEqual(current.sessionID, legacy.sessionID)

        let reloaded = FileActiveSessionStore(directory: dir, account: { signedIn })
        var examined: [ActiveSessionSnapshot] = []
        signedIn = bob
        await reloaded.recoverHeldReceipts(expiresBefore: .distantPast, canRestore: { false }) { snapshot in
            examined.append(snapshot); return .accepted
        }
        XCTAssertTrue(examined.isEmpty)
        signedIn = alice
        await reloaded.recoverHeldReceipts(expiresBefore: .distantPast, canRestore: { false }) { snapshot in
            examined.append(snapshot); return .awaitingVerification
        }
        XCTAssertEqual(examined, [legacy])
        await reloaded.recoverHeldReceipts(expiresBefore: .distantPast, canRestore: { false }) { snapshot in
            examined.append(snapshot); return .accepted
        }
        XCTAssertEqual(examined, [legacy, legacy])
        XCTAssertEqual(reloaded.load(), current)
        await reloaded.recoverHeldReceipts(expiresBefore: .distantPast, canRestore: { false }) { _ in
            XCTFail("Accepted receipt was retained"); return .accepted
        }
    }

    func testOfflineAcceptanceRemovesEditableSnapshot() async {
        let store = FileActiveSessionStore(directory: tempDir())
        let writer = MockSessionWriter()
        writer.failAlways = URLError(.notConnectedToInternet)
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(), historyRepo: MockHistoryRepository(),
                                       sessionWriter: writer, store: store)
        model.startWorkout(ActiveWorkoutSample.workout)
        model.beginSets()
        model.logSet(reps: 8, weight: 42)
        model.finishEarly()
        await model.finishAndSave()
        XCTAssertEqual(model.saveState, .pendingSync)
        XCTAssertNil(store.load())
        model.beginSets() // A late transition must not revive the accepted snapshot.
        XCTAssertNil(store.load())
    }

    func testClearRemovesSnapshot() {
        let dir = tempDir()
        let store = FileActiveSessionStore(directory: dir)
        store.save(loggedSnapshot())
        store.clear()
        XCTAssertNil(store.load())
        XCTAssertNil(FileActiveSessionStore(directory: dir).load())
    }

    func testStaleVersionDiscarded() {
        let dir = tempDir()
        var snap = loggedSnapshot()
        snap.version = ActiveSessionSnapshot.currentVersion + 1   // simulate an older build's shape
        FileActiveSessionStore(directory: dir).save(snap)
        XCTAssertNil(FileActiveSessionStore(directory: dir).load())
    }

    func testCorruptFileDiscarded() {
        let dir = tempDir()
        try? "not json".data(using: .utf8)!
            .write(to: dir.appendingPathComponent("active-session.json"))
        XCTAssertNil(FileActiveSessionStore(directory: dir).load())
    }

    func testMissingFileLoadsNil() {
        XCTAssertNil(FileActiveSessionStore(directory: tempDir()).load())
    }

    // MARK: - model persistence triggers

    func testStartAndLogPersist() {
        let spy = Spy()
        let m = model(store: spy)
        m.startWorkout(ActiveWorkoutSample.workout)
        XCTAssertGreaterThanOrEqual(spy.saveCount, 1)   // snapshotted on start
        m.beginSets()
        m.logSet(reps: 8, weight: 60)
        // The most recent save reflects the logged work and advanced step.
        XCTAssertEqual(spy.saved?.loggedSets.isEmpty, false)
        XCTAssertEqual(spy.saved?.stepIdx, m.stepIdx)
        XCTAssertEqual(spy.saved?.phase, m.phase)
    }

    func testEndWorkoutClearsSnapshot() {
        let spy = Spy()
        let m = model(store: spy)
        m.startWorkout(ActiveWorkoutSample.workout)
        m.endWorkout()
        XCTAssertGreaterThanOrEqual(spy.clearCount, 1)
        XCTAssertNil(spy.saved)
    }

    func testSuccessfulSaveClearsSnapshot() async {
        let spy = Spy()
        let m = model(store: spy)
        m.startWorkout(ActiveWorkoutSample.workout)
        m.beginSets()
        m.logSet(reps: 5, weight: 80)
        await m.finishAndSave()
        // A successful save tears down via endWorkout → clears the snapshot.
        XCTAssertEqual(m.saveState, .saved)
        XCTAssertGreaterThanOrEqual(spy.clearCount, 1)
        XCTAssertNil(spy.saved)
    }

    func testPersistIgnoredWhenInactive() {
        let spy = Spy()
        let m = model(store: spy)
        // Never started: any incidental transition must not write a phantom session.
        m.beginSets()
        XCTAssertEqual(spy.saveCount, 0)
    }

    // MARK: - restore

    func testRestoreRehydratesState() {
        let snap = loggedSnapshot()
        let spy = Spy()
        let m = model(store: spy)
        XCTAssertFalse(m.isActive)
        m.restore(from: snap)

        XCTAssertTrue(m.isActive)
        XCTAssertEqual(m.workout.id, snap.workout.id)
        XCTAssertEqual(m.phase, snap.phase)
        XCTAssertEqual(m.stepIdx, snap.stepIdx)
        XCTAssertEqual(m.doneSteps, snap.doneSteps)
        XCTAssertEqual(m.loggedSets.count, snap.loggedSets.count)
        // Steps are rebuilt from the workout, never persisted.
        XCTAssertEqual(m.steps, buildSteps(snap.workout))
        // The rehydrated session is re-persisted so it's authoritative going forward.
        XCTAssertNotNil(spy.saved)
    }

    func testRestoreRejectsEmptyWorkout() {
        let spy = Spy()
        let m = model(store: spy)
        let empty = ActiveSessionSnapshot(workout: Workout(name: "", order: 0, exercises: []),
                                          phase: .active, stepIdx: 0, doneSteps: [],
                                          swaps: [:], loggedSets: [:], startedAt: .now,
                                          restEndsAt: nil)
        m.restore(from: empty)
        XCTAssertFalse(m.isActive)          // nothing runnable → no takeover
        XCTAssertGreaterThanOrEqual(spy.clearCount, 1)   // and the junk snapshot is dropped
    }

    func testRestoreClampsOutOfRangeStep() {
        var snap = loggedSnapshot()
        snap.stepIdx = 9_999            // e.g. a workout edited down between runs
        let m = model(store: NoopActiveSessionStore())
        m.restore(from: snap)
        XCTAssertEqual(m.stepIdx, m.steps.count - 1)   // clamped in-bounds, no crash
    }
}
