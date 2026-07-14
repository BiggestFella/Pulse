import Foundation
import WatchConnectivity

/// Watch-side real transport. Receives the latest snapshot via
/// `didReceiveApplicationContext` (always the freshest phone truth, so a
/// reconnect reconciles automatically) and sends commands via `sendMessage`.
/// Commands sent while unreachable (or before activation completes) are queued
/// and flushed in order once the phone is reachable again (BAK-238), so sets
/// logged on the wrist with the phone out of range still land. The phone stays
/// authoritative — replayed commands pass its usual phase guards, and the
/// queue's max-age drop keeps a stale backlog from firing into a later session.
final class WCSessionWatchSyncChannel: NSObject, WorkoutSyncChannel, WCSessionDelegate {
    private let session: WCSession
    private var stateHandler: ((WorkoutSyncSnapshot) -> Void)?
    /// Main-thread confined: `send(command:)` comes from the `@MainActor`
    /// model and the delegate callbacks hop to main before flushing.
    private var queue = WorkoutCommandQueue()

    init(session: WCSession = .default) {
        self.session = session
        super.init()
        guard WCSession.isSupported() else { return }
        session.delegate = self
        session.activate()
    }

    func send(state: WorkoutSyncSnapshot) { /* watch does not send state */ }

    func send(command: WorkoutCommand) {
        guard session.activationState == .activated, session.isReachable else {
            queue.enqueue(command)              // replayed on reconnect
            return
        }
        deliver(command)
    }

    func onState(_ handler: @escaping (WorkoutSyncSnapshot) -> Void) {
        stateHandler = handler
        // Replay the context already received before the handler was set.
        if let data = session.receivedApplicationContext["state"] as? Data,
           let state = try? JSONDecoder().decode(WorkoutSyncSnapshot.self, from: data) {
            DispatchQueue.main.async { handler(state) }
        }
    }

    func onCommand(_ handler: @escaping (WorkoutCommand) -> Void) { /* watch receives state, not commands */ }

    private func deliver(_ command: WorkoutCommand) {
        guard let data = try? JSONEncoder().encode(command) else { return }
        session.sendMessage(["command": data], replyHandler: nil, errorHandler: nil)
    }

    /// Reachability (or activation) returned — replay whatever was queued, in
    /// order. The phone applies each through `WorkoutCommandApplier`'s phase
    /// guards and re-broadcasts fresh truth, which reconciles the watch UI.
    private func flushQueuedCommands() {
        guard session.activationState == .activated, session.isReachable,
              !queue.isEmpty else { return }
        for command in queue.drain() { deliver(command) }
    }

    // MARK: WCSessionDelegate
    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let data = context["state"] as? Data,
              let state = try? JSONDecoder().decode(WorkoutSyncSnapshot.self, from: data) else { return }
        DispatchQueue.main.async { self.stateHandler?(state) }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.flushQueuedCommands() }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.flushQueuedCommands() }
    }
}
