import Foundation

/// Persistence seam for the in-progress session snapshot (BAK-265). Injected into
/// `ActiveWorkoutModel` so the engine can write itself to durable storage on
/// every transition without knowing about the filesystem — and so tests/previews
/// and the `-uiMock` UI-test path can drop in the no-op below.
@MainActor
protocol ActiveSessionPersisting {
    var scope: PendingSessionStore.Scope? { get }
    func migrateLegacySnapshot() async
    func recoverHeldReceipts(expiresBefore: Date, canRestore: () -> Bool,
        verify: (ActiveSessionSnapshot) async -> ActiveSessionSnapshot.ReceiptRecovery) async
    func saveFinishing(_ snapshot: ActiveSessionSnapshot) throws
    /// Write (replacing) the current in-progress session. Best-effort — a failure
    /// must never crash the workout flow.
    func save(_ snapshot: ActiveSessionSnapshot)
    /// The last persisted in-progress session, or `nil` when none is stored (or
    /// it can't be decoded / is the wrong version).
    func load() -> ActiveSessionSnapshot?
    /// Drop any stored session (finished, saved, or abandoned).
    func clear()
}

extension ActiveSessionPersisting {
    var scope: PendingSessionStore.Scope? { .local }
    func migrateLegacySnapshot() async {}
    func recoverHeldReceipts(expiresBefore: Date, canRestore: () -> Bool,
        verify: (ActiveSessionSnapshot) async -> ActiveSessionSnapshot.ReceiptRecovery) async {}
    func saveFinishing(_ snapshot: ActiveSessionSnapshot) throws { save(snapshot) }
    func owns(_ snapshot: ActiveSessionSnapshot) -> Bool {
        guard let scope else { return false }
        return scope.owner == snapshot.ownerID
    }
}

/// The inert seam for tests, previews, and the `-uiMock` UI-test path — the same
/// gating rationale as `NoopRestCueService` / `NoopRestEndNotificationScheduler`
/// (cross-process/disk work stays out of the deterministic UI suite, BAK-264).
struct NoopActiveSessionStore: ActiveSessionPersisting {
    nonisolated init() {}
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
    private let directory: URL
    private var lastWrittenSessionID: UUID?
    private let account: (() -> UUID?)?
    private let ownsLegacyWorkout: ((UUID, UUID) async throws -> Bool)?

    init(directory: URL? = nil, account: (() -> UUID?)? = nil,
         ownsLegacyWorkout: ((UUID, UUID) async throws -> Bool)? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                               in: .userDomainMask)[0]
        self.account = account
        self.ownsLegacyWorkout = ownsLegacyWorkout
    }

    var scope: PendingSessionStore.Scope? {
        guard let account else { return .local }
        return account().map(PendingSessionStore.Scope.account)
    }

    private func file(for scope: PendingSessionStore.Scope) -> URL {
        let folder = scope.owner.map { directory.appendingPathComponent("active-accounts")
            .appendingPathComponent($0.uuidString) } ?? directory
        return folder.appendingPathComponent("active-session.json")
    }

    private func write(_ snapshot: ActiveSessionSnapshot, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }

    func save(_ snapshot: ActiveSessionSnapshot) {
        guard let scope, scope.owner == snapshot.ownerID else { return }
        do { try writeActive(snapshot, in: scope) }
        catch { print("[Pulse] ActiveSessionStore save failed: \(error)") }
    }

    func saveFinishing(_ snapshot: ActiveSessionSnapshot) throws {
        guard let scope, scope.owner == snapshot.ownerID else { throw PendingSessionAccountError() }
        try writeActive(snapshot, in: scope)
    }

    private func writeActive(_ snapshot: ActiveSessionSnapshot, in scope: PendingSessionStore.Scope) throws {
        if let id = snapshot.sessionID, id != lastWrittenSessionID, scope.owner != nil,
           let previous = load(), let key = previous.legacyReceiptAnchor,
           !snapshot.loggedSets.values.contains(where: { $0.id == key }) {
            // A new workout can begin while verification is offline or suspended.
            // Persist the old receipt before replacing the active slot.
            try write(previous, to: heldDirectory(for: scope).appendingPathComponent(key.uuidString + ".json"))
        }
        try write(snapshot, to: file(for: scope))
        lastWrittenSessionID = snapshot.sessionID
    }

    private func heldDirectory(for scope: PendingSessionStore.Scope) -> URL {
        file(for: scope).deletingLastPathComponent().appendingPathComponent("unverified-receipts")
    }

    func recoverHeldReceipts(expiresBefore: Date, canRestore: () -> Bool,
        verify: (ActiveSessionSnapshot) async -> ActiveSessionSnapshot.ReceiptRecovery) async {
        guard let scope, scope.owner != nil else { return }
        let directory = heldDirectory(for: scope)
        let paths = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in paths where url.pathExtension == "json" {
            guard self.scope == scope else { return }
            guard let bytes = try? Data(contentsOf: url),
                  var held = try? JSONDecoder().decode(ActiveSessionSnapshot.self, from: bytes),
                  held.ownerID == scope.owner, held.legacyReceiptAnchor != nil else { continue }
            let result = await verify(held)
            guard self.scope == scope else { return }
            guard (try? Data(contentsOf: url)) == bytes else { continue }
            switch result {
            case .awaitingVerification: continue
            case .accepted: break
            case .resumable, .finishMissingSets:
                if case .finishMissingSets(let recorded) = result {
                    held.sessionID = recorded.id
                    held.finishingSession = recorded
                }
                if held.finishingSession != nil || held.startedAt >= expiresBefore {
                    // A held record may only occupy a vacant active slot.
                    let active = file(for: scope)
                    guard canRestore(), !FileManager.default.fileExists(atPath: active.path) else { continue }
                    do { try write(held, to: active) }
                    catch { continue }
                }
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func load() -> ActiveSessionSnapshot? {
        guard let scope else { return nil }
        let url = file(for: scope)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let snapshot = try? JSONDecoder().decode(ActiveSessionSnapshot.self, from: data),
              snapshot.version == ActiveSessionSnapshot.currentVersion else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return snapshot.ownerID == scope.owner ? snapshot : nil
    }

    func clear() {
        guard let scope else { return }
        try? FileManager.default.removeItem(at: file(for: scope))
    }

    func migrateLegacySnapshot() async {
        guard case let .account(owner) = scope, let ownsLegacyWorkout else { return }
        let old = file(for: .local), destination = file(for: .account(owner))
        guard let bytes = try? Data(contentsOf: old),
              var snapshot = try? JSONDecoder().decode(ActiveSessionSnapshot.self, from: bytes),
              snapshot.version == ActiveSessionSnapshot.currentVersion, snapshot.ownerID == nil else { return }
        do {
            guard try await ownsLegacyWorkout(snapshot.workout.id, owner), scope == .account(owner),
                  (try? Data(contentsOf: old)) == bytes else { return }
            snapshot.ownerID = owner
            // Another active session may have started while ownership was checked.
            // Keep both records recoverable until the newer session finishes.
            if FileManager.default.fileExists(atPath: destination.path) {
                guard let current = load() else { return }
                if current.sessionID != snapshot.sessionID || current.startedAt != snapshot.startedAt {
                    guard let key = snapshot.legacyReceiptAnchor else { return }
                    try write(snapshot, to: heldDirectory(for: .account(owner))
                        .appendingPathComponent(key.uuidString + ".json"))
                }
            } else {
                try write(snapshot, to: destination)
            }
            try FileManager.default.removeItem(at: old)
        } catch { /* Preserve the original for a later authenticated recovery. */ }
    }
}
