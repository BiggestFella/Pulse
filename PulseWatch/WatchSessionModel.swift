import Foundation
import Observation

/// Watch-side `@Observable` model. Holds the latest phone snapshot, exposes
/// derived display state, and sends commands. It NEVER mutates session truth —
/// it asks the phone, and reflects whatever snapshot comes back. Rest cues are
/// (re)scheduled as local notifications on every snapshot so they fire even
/// when watchOS suspends the app on wrist-down (BAK-230).
@MainActor
@Observable
final class WatchSessionModel {
    private(set) var snapshot: WorkoutSyncSnapshot = .idle
    /// Live heart rate / active calories from the watch's own HealthKit
    /// session (BAK-238). Empty until the first sample lands.
    private(set) var metrics = WorkoutHealthMetrics()
    private let channel: WorkoutSyncChannel
    private let restCues: RestCueScheduling
    private let health: WorkoutHealthSessionControlling?

    /// `health` defaults to nil so previews/stubs stay inert — only the real
    /// app entry point wires the HealthKit-backed controller.
    init(channel: WorkoutSyncChannel,
         restCues: RestCueScheduling = UNRestCueScheduler(),
         health: WorkoutHealthSessionControlling? = nil) {
        self.channel = channel
        self.restCues = restCues
        self.health = health
        channel.onState { [weak self] state in
            Task { @MainActor in self?.receive(state) }
        }
        health?.onMetrics = { [weak self] metrics in
            self?.metrics = metrics
        }
    }

    /// Apply an inbound snapshot (last-write-wins) and reschedule the rest cues
    /// from the absolute `restEndsAt`. Reconciles to the phone on every push:
    /// an adjusted rest re-times the cues, a skip/advance clears them, and an
    /// out-of-range reconnect re-schedules from fresh truth.
    func receive(_ state: WorkoutSyncSnapshot, now: Date = Date()) {
        snapshot = state
        let resting = state.phase == .rest && state.soundOnRestEnd
        restCues.schedule(restEndsAt: resting ? state.restEndsAt : nil, now: now)
        // Mirror the phone session into a watch-native HKWorkoutSession
        // (BAK-238): start while the phone is mid-workout, end + save when it
        // reaches the summary or goes idle. `startIfNeeded` is idempotent, so
        // driving it from every snapshot also recovers after a watch relaunch
        // mid-session.
        if state.mirrorsRunningSession {
            health?.startIfNeeded()
        } else {
            health?.end()
            metrics = WorkoutHealthMetrics()
        }
    }

    // MARK: - commands (fire-and-forget; phone re-broadcasts the result)
    func logSet() {
        guard snapshot.targetReady != false else { return }
        channel.send(command: snapshot.targetID.map(WorkoutCommand.confirmSet) ?? .logSet)
    }
    func skipSet()          { channel.send(command: .skipSet) }
    func skipRest()         { channel.send(command: .skipRest) }
    func adjustRest(_ d: TimeInterval) { channel.send(command: .adjustRest(delta: d)) }

    // MARK: - derived display
    /// `targetWeight` is canonical kg; render in the phone's display unit
    /// (BAK-239). An older phone build sends no `unit` → fall back to kg.
    var weightLabel: String {
        guard snapshot.targetReady != false else { return "—" }
        guard let w = snapshot.targetWeight, w > 0 else { return "BW" }
        let unit = snapshot.unit ?? .kg
        return "\(unit.numeral(fromKg: w)) \(unit.suffix)"
    }
    var repsLabel: String {
        guard snapshot.targetReady != false else { return "—" }
        return snapshot.isFailure ? "∞" : "\(snapshot.targetReps ?? 0)"
    }
}
