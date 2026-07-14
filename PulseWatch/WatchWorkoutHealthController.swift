import Foundation
import HealthKit

/// Seam between `WatchSessionModel` and HealthKit so the model stays
/// constructible without touching the real (device-only) health store —
/// previews and stubs pass `nil`/a fake and stay inert, matching the repo's
/// seam-first convention (`RestCueScheduling`).
@MainActor
protocol WorkoutHealthSessionControlling: AnyObject {
    /// Fired on the main actor whenever a fresh heart-rate / calorie reading
    /// lands during a running session.
    var onMetrics: ((WorkoutHealthMetrics) -> Void)? { get set }
    /// Begin an `HKWorkoutSession` unless one is already starting or running
    /// (idempotent — `WatchSessionModel` calls this on every active snapshot).
    func startIfNeeded()
    /// End the running session and save the workout — with its collected HR /
    /// energy samples — to HealthKit. No-op when nothing is running.
    func end()
}

/// Real controller: mirrors the phone's session into a watch-native
/// `HKWorkoutSession` + `HKLiveWorkoutBuilder` (BAK-238). Starting the session
/// is what turns the mirror into a tracker — it keeps the watch app alive in
/// the background for the workout's duration and streams heart rate + active
/// calories for free. Authorization is requested lazily on the first start
/// (HealthKit access must be granted on the watch itself). Every failure path
/// is swallowed: a denied permission or store error degrades to "no metrics
/// strip", never a crash — the set/rest mirror keeps working regardless.
@MainActor
final class WatchHealthKitSessionController: NSObject, WorkoutHealthSessionControlling {
    /// `starting` covers the async gap between `startIfNeeded()` and the
    /// builder collecting; `end()` during that gap flips straight to `ending`
    /// and `start()` performs the teardown itself once setup lands.
    private enum Phase { case idle, starting, running, ending }

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var phase: Phase = .idle
    private var metrics = WorkoutHealthMetrics()

    var onMetrics: ((WorkoutHealthMetrics) -> Void)?

    func startIfNeeded() {
        guard phase == .idle, HKHealthStore.isHealthDataAvailable() else { return }
        phase = .starting
        Task { await start() }
    }

    func end() {
        switch phase {
        case .idle, .ending:
            return
        case .starting:
            phase = .ending                    // start() finishes the teardown
        case .running:
            phase = .ending
            Task { await finish() }
        }
    }

    private func start() async {
        do {
            try await requestAuthorization()
            let config = HKWorkoutConfiguration()
            config.activityType = .traditionalStrengthTraining
            config.locationType = .indoor
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store,
                                                         workoutConfiguration: config)
            builder.delegate = self
            session.delegate = self
            let startDate = Date()
            session.startActivity(with: startDate)
            try await builder.beginCollection(at: startDate)
            self.session = session
            self.builder = builder
            if phase == .ending {              // ended while still starting
                await finish()
            } else {
                phase = .running
            }
        } catch {
            print("[PulseWatch] HealthKit session start failed (ignored): \(error)")
            reset()
        }
    }

    /// Share workout + the sample types the live builder collects; read HR and
    /// active energy so the live data source can stream them.
    private func requestAuthorization() async throws {
        var share: Set<HKSampleType> = [.workoutType()]
        var read: Set<HKObjectType> = []
        for id in [HKQuantityTypeIdentifier.heartRate, .activeEnergyBurned] {
            guard let type = HKObjectType.quantityType(forIdentifier: id) else { continue }
            share.insert(type)
            read.insert(type)
        }
        try await store.requestAuthorization(toShare: share, read: read)
    }

    /// End collection and save the `HKWorkout` (with its HR/energy samples).
    /// Best-effort like the phone-side Health export: a save failure is logged
    /// and dropped — the canonical session save lives on the phone.
    private func finish() async {
        session?.end()
        do {
            try await builder?.endCollection(at: Date())
            _ = try await builder?.finishWorkout()
        } catch {
            print("[PulseWatch] HealthKit workout save failed (ignored): \(error)")
        }
        reset()
    }

    private func reset() {
        session = nil
        builder = nil
        phase = .idle
        metrics = WorkoutHealthMetrics()
    }
}

// MARK: - HKLiveWorkoutBuilderDelegate
extension WatchHealthKitSessionController: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder,
                                    didCollectDataOf collectedTypes: Set<HKSampleType>) {
        // Runs on HealthKit's queue — pull the numbers here, publish on main.
        var bpm: Double?
        var kcal: Double?
        if let type = HKQuantityType.quantityType(forIdentifier: .heartRate),
           collectedTypes.contains(type) {
            let perMinute = HKUnit.count().unitDivided(by: .minute())
            bpm = workoutBuilder.statistics(for: type)?
                .mostRecentQuantity()?.doubleValue(for: perMinute)
        }
        if let type = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
           collectedTypes.contains(type) {
            kcal = workoutBuilder.statistics(for: type)?
                .sumQuantity()?.doubleValue(for: .kilocalorie())
        }
        guard bpm != nil || kcal != nil else { return }
        Task { @MainActor in
            self.metrics.merge(heartRateBPM: bpm, activeCalories: kcal)
            self.onMetrics?(self.metrics)
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

// MARK: - HKWorkoutSessionDelegate
extension WatchHealthKitSessionController: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState,
                                    date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didFailWithError error: Error) {
        // Session died underneath us (e.g. system reclaim). Discard the partial
        // builder and drop back to idle so the next snapshot can start fresh.
        Task { @MainActor in
            print("[PulseWatch] HealthKit session failed (ignored): \(error)")
            self.builder?.discardWorkout()
            self.reset()
        }
    }
}
