import XCTest
@testable import Pulse

@MainActor
final class PendingSessionStoreTests: XCTestCase {
    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func session() -> WorkoutSession {
        WorkoutSession(workoutID: UUID(), startedAt: .now, endedAt: .now,
                       sets: [SessionSet(exerciseID: UUID(), order: 0, reps: 5, weight: 100, type: .working)])
    }

    func testEnqueuePersistsAndReloads() {
        let dir = tempDir()
        let store = PendingSessionStore(directory: dir)
        let s = session()
        store.enqueue(s)
        XCTAssertEqual(store.pendingCount, 1)
        // A new instance pointed at the same dir == app relaunch: it reloads.
        let reloaded = PendingSessionStore(directory: dir)
        XCTAssertEqual(reloaded.pendingCount, 1)
        XCTAssertEqual(reloaded.all().first?.id, s.id)
    }

    func testRemoveClearsAndPersists() {
        let dir = tempDir()
        let store = PendingSessionStore(directory: dir)
        let s = session(); store.enqueue(s)
        store.remove(id: s.id)
        XCTAssertTrue(store.isEmpty)
        XCTAssertTrue(PendingSessionStore(directory: dir).isEmpty)
    }

    func testEnqueueReplacesByID() {
        let store = PendingSessionStore(directory: tempDir())
        let s = session()
        store.enqueue(s); store.enqueue(s)
        XCTAssertEqual(store.pendingCount, 1)   // same id replaces — no duplicates
    }

    func testRoundTripsSetData() {
        let dir = tempDir()
        let s = session()
        PendingSessionStore(directory: dir).enqueue(s)
        let reloaded = PendingSessionStore(directory: dir).all().first
        XCTAssertEqual(reloaded?.sets.first?.reps, 5)
        XCTAssertEqual(reloaded?.sets.first?.weight, 100)
    }

    // MARK: - BAK-211: buffered-session decode compatibility

    // A buffer written before `workoutName` existed on WorkoutSession must still
    // decode after the upgrade — the new field is optional-with-default, so the
    // missing key reads back as nil instead of dropping the entry.
    func testDecodesBufferedSessionsWithoutWorkoutNameField() throws {
        let dir = tempDir()
        var s = session()
        s.workoutName = "Push"   // ensure the key is present before we strip it
        PendingSessionStore(directory: dir).enqueue(s)
        // Rewrite the persisted JSON as its pre-BAK-211 shape (no workoutName).
        let url = dir.appendingPathComponent("pending-sessions.json")
        var array = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertNotNil(array[0].removeValue(forKey: "workoutName"))
        try JSONSerialization.data(withJSONObject: array).write(to: url)

        let reloaded = PendingSessionStore(directory: dir)
        XCTAssertEqual(reloaded.pendingCount, 1)
        XCTAssertEqual(reloaded.all().first?.id, s.id)
        XCTAssertNil(reloaded.all().first?.workoutName)
        XCTAssertEqual(reloaded.all().first?.workoutID, s.workoutID)
    }

    // MARK: - BAK-214: lenient loading

    private func bufferURL(in dir: URL) -> URL {
        dir.appendingPathComponent("pending-sessions.json")
    }
    private func asideFiles(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.contains("unreadable-") }
    }

    // One undecodable element must not wipe the whole buffer — the good entries
    // survive and the original bytes are set aside.
    func testPartialDecodeKeepsGoodEntries() throws {
        let dir = tempDir()
        let store = PendingSessionStore(directory: dir)
        let a = session(), b = session()
        store.enqueue(a); store.enqueue(b)
        // Corrupt one element in place (schema drift / bad write), keeping valid JSON.
        var array = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: bufferURL(in: dir))) as? [[String: Any]])
        XCTAssertEqual(array.count, 2)
        array[0] = ["garbage": true]   // no id/startedAt/sets → element decode fails
        try JSONSerialization.data(withJSONObject: array).write(to: bufferURL(in: dir))

        let reloaded = PendingSessionStore(directory: dir)
        XCTAssertEqual(reloaded.pendingCount, 1)          // good entry kept…
        XCTAssertEqual(reloaded.all().first?.id, b.id)
        XCTAssertEqual(asideFiles(in: dir).count, 1)      // …and nothing silently lost
    }

    // A wholly unreadable file is renamed aside, not clobbered by the next persist.
    func testUnreadableFilePreservedAside() throws {
        let dir = tempDir()
        let garbage = Data("not json at all".utf8)
        try garbage.write(to: bufferURL(in: dir))

        let store = PendingSessionStore(directory: dir)
        XCTAssertEqual(store.pendingCount, 0)
        let aside = asideFiles(in: dir)
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: aside[0]), garbage)  // original bytes intact

        // The next persist writes fresh state without touching the set-aside copy.
        store.enqueue(session())
        XCTAssertEqual(PendingSessionStore(directory: dir).pendingCount, 1)
        XCTAssertEqual(try Data(contentsOf: aside[0]), garbage)
    }

    // MARK: - BAK-214: quarantine

    func testQuarantineMovesEntryAndPersistsSeparately() {
        let dir = tempDir()
        let store = PendingSessionStore(directory: dir)
        let s = session()
        store.enqueue(s)
        store.quarantine(id: s.id)
        XCTAssertEqual(store.pendingCount, 0)
        XCTAssertEqual(store.quarantinedCount, 1)
        let reloaded = PendingSessionStore(directory: dir)
        XCTAssertEqual(reloaded.quarantinedCount, 1)      // survives relaunch
        XCTAssertEqual(reloaded.quarantined.first?.id, s.id)
    }

    func testRequeueQuarantinedPutsEntryBackInQueue() {
        let dir = tempDir()
        let store = PendingSessionStore(directory: dir)
        let s = session()
        store.enqueue(s)
        store.quarantine(id: s.id)
        store.requeueQuarantined()
        XCTAssertEqual(store.pendingCount, 1)
        XCTAssertEqual(store.quarantinedCount, 0)
        XCTAssertEqual(PendingSessionStore(directory: dir).quarantinedCount, 0)
    }
}
