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
