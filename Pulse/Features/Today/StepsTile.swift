import SwiftUI
import Observation

/// Compact "steps today" readout for the Today dashboard. Renders nothing until
/// Health is connected and has data, so it never nags or shows an empty box on Today.
struct StepsTile: View {
    @Environment(Theme.self) private var theme
    @State private var model: StepsTileModel

    init(health: any HealthService) {
        _model = State(initialValue: StepsTileModel(health: health))
    }

    var body: some View {
        Group {
            if let steps = model.steps, steps > 0 {
                HStack(spacing: theme.spacing[2]) {
                    Image(systemName: "figure.walk")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(theme.onAccent)
                        .frame(width: 32, height: 32)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: theme.spacing[0]))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("STEPS TODAY")
                            .pulseStyle(.eyebrow)
                            .foregroundStyle(theme.inkSoft)
                        Text(steps.formatted(.number))
                            .font(PulseFont.oswald("Oswald-Bold", size: 22))
                            .foregroundStyle(theme.ink)
                    }
                    Spacer()
                }
                .padding(theme.spacing[3])
                .frame(maxWidth: .infinity)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("today.steps")
            }
        }
        .task { await model.loadIfNeeded() }
    }
}

/// Loads today's step count for `StepsTile`, keeping the data/auth logic out of the
/// view (one `@Observable` model per surface, like the rest of the app — so it's
/// unit-testable). Read authorization is undiscoverable on iOS, so it reads whenever
/// Health is available and the user has engaged with permissions (authorized OR
/// denied) — mirroring `HealthModel.load()` — and degrades to `nil` when access wasn't
/// granted, so the tile self-hides instead of showing a stale/empty box.
@MainActor
@Observable
final class StepsTileModel {
    private(set) var steps: Int?
    private let health: any HealthService
    private var didLoad = false

    init(health: any HealthService) { self.health = health }

    func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true
        guard health.isAvailable else { return }
        switch health.authorizationState() {
        case .unavailable, .notDetermined: return
        case .authorized, .denied: steps = try? await health.steps(on: Date())
        }
    }
}
