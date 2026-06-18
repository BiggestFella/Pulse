import SwiftUI

/// Compact "steps today" readout for the Today dashboard. Self-contained: it pulls
/// from the injected `HealthService` and renders nothing until Health is connected
/// and has data, so it never nags or shows an empty box on Today.
struct StepsTile: View {
    @Environment(Theme.self) private var theme
    let health: any HealthService
    @State private var steps: Int?
    @State private var didLoad = false

    var body: some View {
        Group {
            if let steps, steps > 0 {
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
        .task {
            guard !didLoad else { return }
            didLoad = true
            guard health.isAvailable, health.authorizationState() == .authorized else { return }
            steps = try? await health.steps(on: Date())
        }
    }
}
