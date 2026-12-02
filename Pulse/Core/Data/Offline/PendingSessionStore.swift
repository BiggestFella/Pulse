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
    enum Scope: Hashable {
        case local
        case account(UUID)

        var owner: UUID? {
            if case let .account(id) = self { return id }
            return nil
        }
    }

    private let directory: URL
    private let account: (() -> UUID?)?
    private let ownsLegacySession: ((WorkoutSession, UUID) async throws -> Bool)?
    @ObservationIgnored private var loadedScope: Scope?
    @ObservationIgnored private var loadedFiles: PendingSessionFiles?

    init(directory: URL? = nil, account: (() -> UUID?)? = nil,
         ownsLegacySession: ((WorkoutSession, UUID) async throws -> Bool)? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                                in: .userDomainMask)[0]
        self.account = account
        self.ownsLegacySession = ownsLegacySession
    }

    /// Only the mock and standalone test stores use the local scope.
    var scope: Scope? {
        guard let account else { return .local }
        return account().map(Scope.account)
    }

    private func files(for scope: Scope) -> PendingSessionFiles {
        if loadedScope == scope, let loadedFiles { return loadedFiles }
        let path: URL
        switch scope {
        case .local: path = directory
        case .account(let id):
            path = directory.appendingPathComponent("pending-accounts").appendingPathComponent(id.uuidString)
        }
        let files = PendingSessionFiles(directory: path)
        loadedScope = scope
        loadedFiles = files
        return files
    }

    private var current: PendingSessionFiles? { scope.map(files(for:)) }
    var pending: [WorkoutSession] { current?.pending ?? [] }
    var quarantined: [WorkoutSession] { current?.quarantined ?? [] }
    var isEmpty: Bool { pending.isEmpty }
    var pendingCount: Int { pending.count }
    var quarantinedCount: Int { quarantined.count }
    // An async writer pins the originating scope. Synchronous UI reads resolve
    // the account afresh, including returning an empty queue after sign-out.
    private func queue(in scope: Scope?) -> PendingSessionFiles? { (scope ?? self.scope).map(files(for:)) }
    func enqueueDurably(_ session: WorkoutSession, in scope: Scope) throws {
        try files(for: scope).enqueueDurably(session)
    }

    func all(in scope: Scope? = nil) -> [WorkoutSession] { queue(in: scope)?.pending ?? [] }
    func enqueue(_ session: WorkoutSession, in scope: Scope? = nil) { queue(in: scope)?.enqueue(session) }
    func remove(id: UUID, in scope: Scope? = nil) { queue(in: scope)?.remove(id: id) }
    func quarantine(id: UUID, in scope: Scope? = nil) { queue(in: scope)?.quarantine(id: id) }
    func requeueQuarantined() { current?.requeueQuarantined() }

    /// Previous releases had no owner field. Claim a row only when the service
    /// confirms ownership, retaining unknown rows in their original file.
    func migrateLegacySessions() async {
        guard case let .account(owner) = scope, let ownsLegacySession else { return }
        let legacy = PendingSessionFiles(directory: directory, preserveUnreadableFiles: true)
        let entries = legacy.pending.map { ($0, false) } + legacy.quarantined.map { ($0, true) }
        for (session, wasQuarantined) in entries {
            do {
                guard scope == .account(owner) else { return }
                let owned = try await ownsLegacySession(session, owner)
                guard scope == .account(owner) else { return }
                if owned {
                    let destination = files(for: .account(owner))
                    try destination.importLegacy(session, quarantined: wasQuarantined)
                    try legacy.retireLegacy(session.id, quarantined: wasQuarantined)
                }
            } catch { return }  // Preserve the source and retry on the next flush.
        }
    }
}

@MainActor
@Observable
private final class PendingSessionFiles {
    private let fileURL: URL
    private let quarantineURL: URL
    private(set) var pending: [WorkoutSession] = []
    /// Sessions whose flush hit a hard (permanent) error — kept out of the main
    /// queue and persisted separately so they survive relaunch without blocking
    /// or being retried automatically (BAK-214).
    private(set) var quarantined: [WorkoutSession] = []

    init(directory dir: URL, preserveUnreadableFiles: Bool = false) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("pending-sessions.json")
        self.quarantineURL = dir.appendingPathComponent("quarantined-sessions.json")
        let loadedPending = Self.loadSessions(from: fileURL, setAsideUnreadable: !preserveUnreadableFiles)
        let loadedQuarantine = Self.loadSessions(from: quarantineURL, setAsideUnreadable: !preserveUnreadableFiles)
        // Upgrade reads leave any damaged, unowned file intact for recovery.
        if preserveUnreadableFiles {
            pending = loadedPending.hadUnreadableContent ? [] : loadedPending.sessions
            quarantined = loadedQuarantine.hadUnreadableContent ? [] : loadedQuarantine.sessions
            return
        }
        pending = loadedPending.sessions
        quarantined = loadedQuarantine.sessions
        // Rewrite a partially-readable file as its cleaned state right away so the
        // next launch doesn't re-drop (and re-set-aside) the same entries.
        if loadedPending.hadUnreadableContent { persist() }
        if loadedQuarantine.hadUnreadableContent { persistQuarantine() }
    }

    /// Adds (or replaces, by id) a session and persists. Replace-by-id keeps a
    /// re-attempted save from duplicating its buffered copy.
    func enqueue(_ session: WorkoutSession) {
        do { try enqueueDurably(session) }
        catch { print("[Pulse] PendingSessionStore enqueue failed: \(error)") }
    }

    func enqueueDurably(_ session: WorkoutSession) throws {
        let next = pending.filter { $0.id != session.id } + [session]
        try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
        pending = next
    }

    func remove(id: WorkoutSession.ID) {
        pending.removeAll { $0.id == id }
        persist()
        if quarantined.contains(where: { $0.id == id }) {
            quarantined.removeAll { $0.id == id }
            persistQuarantine()
        }
    }

    /// Moves a pending session into the quarantine so a permanently-failing
    /// entry stops blocking the queue (BAK-214). Persisted to its own file so
    /// the workout is still never lost.
    func quarantine(id: WorkoutSession.ID) {
        guard let session = pending.first(where: { $0.id == id }) else { return }
        let next = quarantined.filter { $0.id != id } + [session]
        do {
            try JSONEncoder().encode(next).write(to: quarantineURL, options: .atomic)
            quarantined = next
            pending.removeAll { $0.id == id }
            persist()
        } catch { print("[Pulse] Could not quarantine queued session: \(error)") }
    }

    /// Puts every quarantined session back at the end of the pending queue —
    /// user-initiated retry only; automatic flushes never touch the quarantine.
    func requeueQuarantined() {
        guard !quarantined.isEmpty else { return }
        let ids = Set(quarantined.map(\.id))
        let next = pending.filter { !ids.contains($0.id) } + quarantined
        do {
            try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
            pending = next
            quarantined = []
            persistQuarantine()
        } catch { print("[Pulse] Could not requeue sessions: \(error)") }
    }

    /// A migration must get a durable acknowledgement from the destination
    /// before removing the only copy from an older installation.
    func importLegacy(_ session: WorkoutSession, quarantined wasQuarantined: Bool) throws {
        if pending.contains(where: { $0.id == session.id }) {
            try JSONEncoder().encode(pending).write(to: fileURL, options: .atomic)
            return
        }
        if quarantined.contains(where: { $0.id == session.id }) {
            try JSONEncoder().encode(quarantined).write(to: quarantineURL, options: .atomic)
            return
        }
        if wasQuarantined {
            let next = quarantined + [session]
            try JSONEncoder().encode(next).write(to: quarantineURL, options: .atomic)
            quarantined = next
        } else {
            let next = pending + [session]
            try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
            pending = next
        }
    }

    func retireLegacy(_ id: UUID, quarantined wasQuarantined: Bool) throws {
        if wasQuarantined {
            let next = quarantined.filter { $0.id != id }
            try JSONEncoder().encode(next).write(to: quarantineURL, options: .atomic)
            quarantined = next
        } else {
            let next = pending.filter { $0.id != id }
            try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
            pending = next
        }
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
    private static func loadSessions(from url: URL, setAsideUnreadable: Bool)
        -> (sessions: [WorkoutSession], hadUnreadableContent: Bool) {
        guard let data = try? Data(contentsOf: url) else { return ([], false) }
        do {
            let entries = try JSONDecoder().decode([LenientSession].self, from: data)
            let sessions = entries.compactMap(\.session)
            if sessions.count < entries.count {
                print("[Pulse] PendingSessionStore: kept \(sessions.count)/\(entries.count) entries in \(url.lastPathComponent); original set aside")
                if setAsideUnreadable { setAside(data, from: url) }
                return (sessions, true)
            }
            return (sessions, false)
        } catch {
            print("[Pulse] PendingSessionStore: unreadable \(url.lastPathComponent) set aside: \(error)")
            if setAsideUnreadable { setAside(data, from: url) }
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
