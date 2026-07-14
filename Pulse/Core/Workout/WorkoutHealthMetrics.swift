import Foundation

/// Live health readings collected on the watch during a workout — the display
/// projection of the watch's own `HKWorkoutSession` (BAK-238). Pure value type
/// with no HealthKit import so it compiles on both iOS and watchOS and the
/// merge/label logic is unit-testable from `PulseTests` (the watch target has
/// no test bundle). Sibling of `WorkoutSyncSnapshot`.
struct WorkoutHealthMetrics: Equatable {
    /// Most recent heart-rate reading, beats per minute. `nil` until the first
    /// sample lands (sensor warm-up, or Health access denied).
    var heartRateBPM: Double?
    /// Running total of active energy burned this session, kilocalories.
    var activeCalories: Double?

    init(heartRateBPM: Double? = nil, activeCalories: Double? = nil) {
        self.heartRateBPM = heartRateBPM
        self.activeCalories = activeCalories
    }

    /// Whether there is anything worth rendering — the watch strip stays
    /// hidden (not zeroed) until the first real sample arrives.
    var hasReadings: Bool { heartRateBPM != nil || activeCalories != nil }

    /// Whole-number BPM, e.g. "128". The view supplies the heart glyph.
    var heartRateLabel: String? { heartRateBPM.map { "\(Int($0.rounded()))" } }

    /// Whole-number kilocalories, e.g. "213". The view supplies the flame glyph.
    var caloriesLabel: String? { activeCalories.map { "\(Int($0.rounded()))" } }

    /// Fold in a fresh sample batch, keeping the last known value for any
    /// metric absent from this batch — HealthKit delivers heart rate and
    /// energy independently, so a calorie-only batch must not blank the HR.
    mutating func merge(heartRateBPM: Double?, activeCalories: Double?) {
        if let heartRateBPM { self.heartRateBPM = heartRateBPM }
        if let activeCalories { self.activeCalories = activeCalories }
    }
}
