import Foundation
import Observation

/// Durable, file-backed buffer for finished workout sessions that haven't yet
/// reached Supabase (BAK-32, approach C). The active flow saves through a
/// `BufferedSessionWriter`, which enqueues here *before* attempting the remote
/// write so a dropped connection at finish never loses the session — the buffer
/// survives app relaunch and is flushed when connectivity returns.
///
/// Sessions whose remote save fails with a permanent (non-offline) error are
/// moved to a separately-persisted quarantine so one poisoned entry can't block
/// the rest of the queue (BAK-214); they rejoin the queue on user-initiated retry.
///
/// `@Observable` so the global "pending sync" indicator (Today tab) tracks the
/// counts reactively. Writes are best-effort: a persistence failure logs and is
/// swallowed — it must never crash the workout flow.
@MainActor
@Observable
final class PendingSessionStore {
    private let fileURL: URL
    private let quarantineURL: URL
    private(set) var pending: [WorkoutSession] = []
    /// Sessions whose flush hit a hard (permanent) error — kept out of the main
    /// queue and persisted separately so they survive relaunch without blocking
    /// or being retried automatically (BAK-214).
    private(set) var quarantined: [WorkoutSession] = []

    var isEmpty: Bool { pending.isEmpty }
    var pendingCount: Int { pending.count }
    var quarantinedCount: Int { quarantined.count }

    /// `directory` is injectable so tests can point at a temp dir; production
    /// uses Application Support (persists across launches; not purged like Caches).
    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("pending-sessions.json")
        self.quarantineURL = dir.appendingPathComponent("quarantined-sessions.json")
        let loadedPending = Self.loadSessions(from: fileURL)
        let loadedQuarantine = Self.loadSessions(from: quarantineURL)
        pending = loadedPending.sessions
        quarantined = loadedQuarantine.sessions
        // Rewrite a partially-readable file as its cleaned state right away so the
        // next launch doesn't re-drop (and re-set-aside) the same entries.
        if loadedPending.hadUnreadableContent { persist() }
        if loadedQuarantine.hadUnreadableContent { persistQuarantine() }
    }

    func all() -> [WorkoutSession] { pending }

    /// Adds (or replaces, by id) a session and persists. Replace-by-id keeps a
    /// re-attempted save from duplicating its buffered copy.
    func enqueue(_ session: WorkoutSession) {
        pending.removeAll { $0.id == session.id }
        pending.append(session)
        persist()
    }

    func remove(id: WorkoutSession.ID) {
        pending.removeAll { $0.id == id }
        persist()
    }

    /// Moves a pending session into the quarantine so a permanently-failing
    /// entry stops blocking the queue (BAK-214). Persisted to its own file so
    /// the workout is still never lost.
    func quarantine(id: WorkoutSession.ID) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        let session = pending.remove(at: i)
        quarantined.removeAll { $0.id == session.id }
        quarantined.append(session)
        persist()
        persistQuarantine()
    }

    /// Puts every quarantined session back at the end of the pending queue —
    /// user-initiated retry only; automatic flushes never touch the quarantine.
    func requeueQuarantined() {
        guard !quarantined.isEmpty else { return }
        for session in quarantined {
            pending.removeAll { $0.id == session.id }
            pending.append(session)
        }
        quarantined = []
        persist()
        persistQuarantine()
    }

    // MARK: - persistence

    /// Decodes a session while tolerating undecodable neighbours: a corrupt or
    /// schema-drifted element decodes to `nil` instead of failing the whole array.
    private struct LenientSession: Decodable {
        let session: WorkoutSession?
        init(from decoder: Decoder) throws {
            session = try? WorkoutSession(from: decoder)
        }
    }

    /// Loads a buffer file. Decode failures never wipe data silently (BAK-214):
    /// undecodable *elements* are dropped (logged) but the good ones survive, and
    /// the original bytes are set aside; a wholly unreadable file is set aside
    /// too, so the next `persist()` can't clobber the only copy.
    private static func loadSessions(from url: URL)
        -> (sessions: [WorkoutSession], hadUnreadableContent: Bool) {
        guard let data = try? Data(contentsOf: url) else { return ([], false) }
        do {
            let entries = try JSONDecoder().decode([LenientSession].self, from: data)
            let sessions = entries.compactMap(\.session)
            if sessions.count < entries.count {
                print("[Pulse] PendingSessionStore: kept \(sessions.count)/\(entries.count) entries in \(url.lastPathComponent); original set aside")
                setAside(data, from: url)
                return (sessions, true)
            }
            return (sessions, false)
        } catch {
            print("[Pulse] PendingSessionStore: unreadable \(url.lastPathComponent) set aside: \(error)")
            setAside(data, from: url)
            return ([], true)
        }
    }

    /// Preserves the raw bytes of a (partially) unreadable buffer next to it,
    /// timestamped, for later recovery/diagnosis.
    private static func setAside(_ data: Data, from url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let asideURL = url.deletingPathExtension()
            .appendingPathExtension("unreadable-\(stamp).json")
        try? data.write(to: asideURL, options: .atomic)
    }

    private func persist() {
        do { try JSONEncoder().encode(pending).write(to: fileURL, options: .atomic) }
        catch { print("[Pulse] PendingSessionStore persist failed: \(error)") }
    }

    private func persistQuarantine() {
        do { try JSONEncoder().encode(quarantined).write(to: quarantineURL, options: .atomic) }
        catch { print("[Pulse] PendingSessionStore quarantine persist failed: \(error)") }
    }
}
