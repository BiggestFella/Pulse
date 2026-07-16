import Foundation

/// Persistence seam for the in-progress session snapshot (BAK-265). Injected into
/// `ActiveWorkoutModel` so the engine can write itself to durable storage on
/// every transition without knowing about the filesystem — and so tests/previews
/// and the `-uiMock` UI-test path can drop in the no-op below.
protocol ActiveSessionPersisting {
    /// Write (replacing) the current in-progress session. Best-effort — a failure
    /// must never crash the workout flow.
    func save(_ snapshot: ActiveSessionSnapshot)
    /// The last persisted in-progress session, or `nil` when none is stored (or
    /// it can't be decoded / is the wrong version).
    func load() -> ActiveSessionSnapshot?
    /// Drop any stored session (finished, saved, or abandoned).
    func clear()
}

/// The inert seam for tests, previews, and the `-uiMock` UI-test path — the same
/// gating rationale as `NoopRestCueService` / `NoopRestEndNotificationScheduler`
/// (cross-process/disk work stays out of the deterministic UI suite, BAK-264).
struct NoopActiveSessionStore: ActiveSessionPersisting {
    func save(_ snapshot: ActiveSessionSnapshot) {}
    func load() -> ActiveSessionSnapshot? { nil }
    func clear() {}
}

/// File-backed store for the single in-progress session, mirroring
/// `PendingSessionStore`'s approach: one JSON file in Application Support
/// (survives relaunch; not purged like Caches), atomic writes, and a tolerant
/// decode that never crashes the flow.
///
/// There is at most one active session, so this is a single-file overwrite —
/// no queue. Writes are best-effort: a persistence failure logs and is swallowed.
final class FileActiveSessionStore: ActiveSessionPersisting {
    private let fileURL: URL

    /// `directory` is injectable so tests can point at a temp dir; production uses
    /// Application Support alongside the pending-sync buffer.
    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("active-session.json")
    }

    func save(_ snapshot: ActiveSessionSnapshot) {
        do { try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic) }
        catch { print("[Pulse] ActiveSessionStore save failed: \(error)") }
    }

    func load() -> ActiveSessionSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        do {
            let snapshot = try JSONDecoder().decode(ActiveSessionSnapshot.self, from: data)
            // A snapshot from an older build with a different shape is discarded
            // rather than resumed into a mismatched engine.
            guard snapshot.version == ActiveSessionSnapshot.currentVersion else {
                print("[Pulse] ActiveSessionStore: ignoring v\(snapshot.version) snapshot (expected v\(ActiveSessionSnapshot.currentVersion))")
                clear()
                return nil
            }
            return snapshot
        } catch {
            // Corrupt / schema-drifted file: drop it so it can't wedge every launch.
            print("[Pulse] ActiveSessionStore: unreadable snapshot discarded: \(error)")
            clear()
            return nil
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
