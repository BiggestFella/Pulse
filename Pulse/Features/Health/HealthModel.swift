import Foundation
import Observation

/// Drives the Health screen: pulls in steps + bodyweight from the `HealthService`
/// and owns the workout-export opt-in. Read-only mirror of Health data (Health is
/// the source of truth), so there's no local persistence — every load re-reads.
@MainActor
@Observable
final class HealthModel {
    enum Phase: Equatable { case loading, needsAuth, unavailable, loaded, error }

    private(set) var phase: Phase = .loading
    private(set) var stepsToday: Int = 0
    private(set) var stepDays: [DaySteps] = []
    private(set) var latestWeight: BodyweightSample?
    private(set) var weightHistory: [BodyweightSample] = []

    /// Device-level "export workouts to Health" switch, persisted on every change.
    var workoutSyncEnabled: Bool {
        didSet { HealthSyncPreference.isWorkoutSyncEnabled = workoutSyncEnabled }
    }

    private let health: any HealthService

    init(health: any HealthService) {
        self.health = health
        self.workoutSyncEnabled = HealthSyncPreference.isWorkoutSyncEnabled
    }

    func load() async {
        guard health.isAvailable else { phase = .unavailable; return }
        switch health.authorizationState() {
        case .unavailable: phase = .unavailable
        case .notDetermined: phase = .needsAuth
        case .authorized, .denied: await refresh()
        }
    }

    /// Prompt for Health access, then load on grant. Triggered by the Connect CTA.
    func connect() async {
        let granted = await health.requestAuthorization()
        if granted {
            await refresh()
        } else {
            phase = health.isAvailable ? .needsAuth : .unavailable
        }
    }

    func retry() async { await load() }

    private func refresh() async {
        phase = .loading
        do {
            stepsToday = try await health.steps(on: Date())
            stepDays = try await health.dailySteps(lastDays: 7)
            latestWeight = try await health.latestBodyweight()
            weightHistory = try await health.bodyweightHistory(lastDays: 90)
            phase = .loaded
        } catch {
            phase = .error
        }
    }

    // MARK: - derived display

    var hasSteps: Bool { stepDays.contains { $0.steps > 0 } }
    /// Max for step-bar scaling, floored at 1 so a lone bar never divides by zero.
    var stepChartMax: Double { Double(max(stepDays.map(\.steps).max() ?? 0, 1)) }
    func stepBarFraction(_ day: DaySteps) -> Double { Double(day.steps) / stepChartMax }
    var stepsTodayDisplay: String { stepsToday.formatted(.number) }

    var hasWeight: Bool { !weightHistory.isEmpty }
    var latestWeightDisplay: String {
        guard let kg = latestWeight?.kg else { return "—" }
        return String(format: "%.1f", kg)
    }
    /// Normalized 0...1 bar height for a weight sample, scaled across the visible
    /// range with headroom so small day-to-day fluctuations stay legible.
    func weightBarFraction(_ sample: BodyweightSample) -> Double {
        let values = weightHistory.map(\.kg)
        guard let lo = values.min(), let hi = values.max(), hi > lo else { return 1 }
        let pad = (hi - lo) * 0.15
        let bottom = lo - pad
        return (sample.kg - bottom) / (hi - bottom)
    }
}
