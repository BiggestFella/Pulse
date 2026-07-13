import SwiftUI

/// App-wide holder for the user's weight-unit preference (BAK-239). One
/// instance is created at the composition root (`PulseApp`), seeded from the
/// persisted `UserSettings` when they load, and written by the You tab's Units
/// row. Everything else reads it — either directly (writers/synchronisers via
/// `.environment(UnitsStore.self)`) or through the read-only
/// `\.weightUnit` environment value below. The persisted truth stays in
/// `SettingsRepository` (`user_settings.units`); this is the in-memory mirror
/// that lets a change propagate across tabs without a reload.
@Observable
final class UnitsStore {
    var unit: Units = .kg
}

/// Read-only environment value for display surfaces. Defaults to `.kg`, so
/// previews and tests render without any injection; `PulseApp` re-injects the
/// live value from `UnitsStore` whenever the preference changes.
private struct WeightUnitKey: EnvironmentKey {
    static let defaultValue: Units = .kg
}

extension EnvironmentValues {
    var weightUnit: Units {
        get { self[WeightUnitKey.self] }
        set { self[WeightUnitKey.self] = newValue }
    }
}
