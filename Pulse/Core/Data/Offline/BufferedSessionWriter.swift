import Foundation
import Supabase

/// Classifies a save failure as "offline" (worth showing the calm pending-sync
/// state and finishing) vs a hard error (keep the blocking BAK-31 retry UI).
/// Buffering is unconditional regardless — this only drives presentation.
enum SaveClassification {
    /// True for the connectivity-related `URLError`s a flaky gym network produces.
    static func isOffline(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut,
             .cannotConnectToHost, .cannotFindHost, .dataNotAllowed,
             .internationalRoamingOff, .callIsActive:
            return true
        default:
            return false
        }
    }

    /// A user-facing message for a hard (non-offline) save failure, naming the actual
    /// cause instead of always blaming the connection. The full error is logged
    /// separately for diagnosis (BAK-65).
    static func failureMessage(for error: Error) -> String {
        if isOffline(error) {
            return "Couldn’t save — check your connection and try again."
        }
        if error is AuthError {
            return "Couldn’t save — you may be signed out. Sign in again, then tap Retry."
        }
        if let pg = error as? PostgrestError {
            return "Couldn’t save — the server rejected it: \(pg.message)"
        }
        return "Couldn’t save your workout — \(error.localizedDescription)"
    }
}

/// The queue captures its owner before any authentication or network await.
enum BufferedSessionAccount {
    @TaskLocal static var owner: UUID?

    static func validate(_ user: UUID) throws {
        if let owner, owner != user { throw PendingSessionAccountError() }
    }
}

struct PendingSessionAccountError: LocalizedError {
    var errorDescription: String? { "Sign in to the account that recorded this workout to sync it." }
}

/// A `SessionWriter` decorator that makes finishing a workout offline-resilient
/// (BAK-32, approach C). It persists the session to a durable `PendingSessionStore`
/// *before* attempting the wrapped remote save, so the session is never lost:
///
/// - success → the buffered copy is removed;
/// - failure → it stays buffered and the error is rethrown, so the active flow
///   can decide between `.pendingSync` (offline) and `.failed` (hard error).
///
/// Buffered sessions are drained by `flushPending()`, which runs on app launch,
/// on foreground, and automatically when the `ConnectivityMonitor` reports the
/// network has come back.
@MainActor
final class BufferedSessionWriter: SessionWriter {
    private let inner: any SessionWriter
    private let store: PendingSessionStore
    private let monitor: any ConnectivityMonitoring
    private var isFlushing = false
    private struct DeliveryKey: Hashable {
        let scope: PendingSessionStore.Scope
        let id: UUID
    }
    private var deliveries: [DeliveryKey: Task<Void, Error>] = [:]

    /// The most recent *hard* (non-offline) flush failure, surfaced so a permanently
    /// stuck buffer isn't silent (BAK-67). Nil while the buffer is healthy or the only
    /// failures are transient/offline; cleared as soon as a flush makes progress.
    private var flushError: (scope: PendingSessionStore.Scope, message: String)?
    var lastFlushError: String? { flushError?.scope == store.scope ? flushError?.message : nil }

    init(wrapping inner: any SessionWriter,
         store: PendingSessionStore,
         monitor: any ConnectivityMonitoring) {
        self.inner = inner
        self.store = store
        self.monitor = monitor
        monitor.onBecameReachable = { [weak self] in
            Task { await self?.flushPending() }
        }
    }

    func save(_ session: WorkoutSession) async throws {
        guard let scope = store.scope else { throw PendingSessionAccountError() }
        if let owner = scope.owner { try BufferedSessionAccount.validate(owner) }
        if let existing = deliveries[DeliveryKey(scope: scope, id: session.id)] {
            return try await existing.value
        }
        try store.enqueueDurably(session, in: scope)
        try await deliver(session, in: scope, automatic: false)
    }

    /// Finish and foreground/reconnect can reach the same record concurrently.
    /// The first delivery owns both its remote write and queue transition.
    private func deliver(_ session: WorkoutSession, in scope: PendingSessionStore.Scope, automatic: Bool) async throws {
        let key = DeliveryKey(scope: scope, id: session.id)
        if let existing = deliveries[key] { return try await existing.value }
        let delivery = Task {
            do {
                try await send(session, in: scope)
                if store.all(in: scope).first(where: { $0.id == session.id }) == session {
                    store.remove(id: session.id, in: scope)
                }
            } catch {
                if automatic, store.scope == scope,
                   store.all(in: scope).first(where: { $0.id == session.id }) == session,
                   !(error is PendingSessionAccountError),
                   !SaveClassification.isOffline(error) {
                    store.quarantine(id: session.id, in: scope)
                    flushError = (scope, SaveClassification.failureMessage(for: error))
                }
                throw error
            }
        }
        deliveries[key] = delivery
        defer { deliveries.removeValue(forKey: key) }
        try await delivery.value
    }

    private func send(_ session: WorkoutSession, in scope: PendingSessionStore.Scope) async throws {
        guard store.scope == scope else { throw PendingSessionAccountError() }
        switch scope {
        case .local: try await inner.save(session)
        case .account(let owner):
            try await BufferedSessionAccount.$owner.withValue(owner) {
                try await inner.save(session)
            }
        }
        guard store.scope == scope else { throw PendingSessionAccountError() }
    }

    /// Drains the buffer best-effort and serially. An offline failure stops the
    /// pass (nothing behind it can succeed until reconnect) and stays quiet. A
    /// hard error (duplicate row, FK, auth) won't fix itself on plain retry, so
    /// the entry is quarantined — persisted separately, surfaced via
    /// `lastFlushError` (BAK-65/BAK-67 channel) — and the pass CONTINUES, so one
    /// poisoned session can never block every session queued behind it (BAK-214).
    func flushPending() async {
        guard !isFlushing, let scope = store.scope else { return }
        isFlushing = true
        defer { isFlushing = false }
        await store.migrateLegacySessions()
        guard store.scope == scope else { return }
        for id in store.all(in: scope).map(\.id) {
            guard store.scope == scope else { return }
            // An earlier await can let a direct save finish or replace a later row.
            guard let session = store.all(in: scope).first(where: { $0.id == id }) else { continue }
            do {
                try await deliver(session, in: scope, automatic: true)
            } catch {
                guard store.scope == scope, !(error is PendingSessionAccountError) else { return }
                if SaveClassification.isOffline(error) { break }
            }
        }
        // Healthy again once nothing sits in quarantine (drained or requeued+saved).
        if store.scope == scope, store.quarantinedCount == 0 { flushError = nil }
    }

    /// User-initiated retry (the Today banner): puts quarantined sessions back
    /// in the queue and flushes. Automatic flushes (launch/foreground/reconnect)
    /// never touch the quarantine, so a permanent failure isn't hammered forever.
    func retryQuarantined() async {
        store.requeueQuarantined()
        await flushPending()
    }
}
