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
    private(set) var weightHistory: [BodyweightSample] = []
    /// The latest weight is the most recent sample *within the loaded window*, so the
    /// headline figure and the trend chart can never disagree (they share one source).
    var latestWeight: BodyweightSample? { weightHistory.last }
    /// Weight-chart scaling, precomputed once per load instead of per bar.
    private var weightScale: (bottom: Double, span: Double)?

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
            // Independent reads — start them together so the live HealthKit path pays
            // the slowest single query, not the sum of all of them.
            async let stepsTodayValue = health.steps(on: Date())
            async let stepDaysValue = health.dailySteps(lastDays: 7)
            async let weightHistoryValue = health.bodyweightHistory(lastDays: 90)
            stepsToday = try await stepsTodayValue
            stepDays = try await stepDaysValue
            weightHistory = try await weightHistoryValue
            weightScale = Self.computeWeightScale(weightHistory)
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
    /// range with headroom so small day-to-day fluctuations stay legible. Uses the
    /// scale computed once at load (`weightScale`), so charting is O(n), not O(n²).
    func weightBarFraction(_ sample: BodyweightSample) -> Double {
        guard let scale = weightScale else { return 1 }
        return (sample.kg - scale.bottom) / scale.span
    }

    /// Min-with-headroom (`bottom`) and the span up to the max; `nil` when there's
    /// nothing to scale (empty history or a single flat value → bars render full).
    private static func computeWeightScale(_ samples: [BodyweightSample]) -> (bottom: Double, span: Double)? {
        let values = samples.map(\.kg)
        guard let lo = values.min(), let hi = values.max(), hi > lo else { return nil }
        let pad = (hi - lo) * 0.15
        let bottom = lo - pad
        return (bottom, hi - bottom)
    }
}
