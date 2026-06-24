import Foundation

/// Device-level switch for exporting finished Pulse workouts to Apple Health.
/// Stored in `UserDefaults` (not Supabase) because Health sync is a property of
/// *this device's* Health database, not the user's cross-device account. Defaults
/// off, so nothing is written to Health until the user opts in from the Health screen.
enum HealthSyncPreference {
    private static let workoutSyncKey = "health.syncWorkouts"

    static var isWorkoutSyncEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: workoutSyncKey) }
        set { UserDefaults.standard.set(newValue, forKey: workoutSyncKey) }
    }
}
