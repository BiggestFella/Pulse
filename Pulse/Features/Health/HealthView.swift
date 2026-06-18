import SwiftUI

/// Apple Health screen (You → YOUR DATA → Health): pulls in steps + bodyweight and
/// exposes the workout-export opt-in. A read-only mirror of Health data; the charts
/// reuse the custom-bar idiom from Stats. All colors/spacing from `Theme`.
struct HealthView: View {
    @Environment(Theme.self) private var theme
    @State private var model: HealthModel

    init(health: any HealthService) {
        _model = State(initialValue: HealthModel(health: health))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spacing[5]) {
                Text("Health.")
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("health.h1")
                content
            }
            .padding(theme.spacing[5])
        }
        .background(theme.bg.ignoresSafeArea())
        .navigationTitle("Health")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 200)
                .accessibilityIdentifier("health.loading")
        case .unavailable:
            unavailableState
        case .needsAuth:
            connectState
        case .error:
            errorState
        case .loaded:
            stepsSection
            weightSection
            syncSection
        }
    }

    // MARK: - Steps

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            eyebrow("STEPS")
            VStack(alignment: .leading, spacing: theme.spacing[3]) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(model.stepsTodayDisplay)
                        .font(PulseFont.oswald("Oswald-Bold", size: 40))
                        .foregroundStyle(theme.ink)
                        .accessibilityIdentifier("health.stepsToday")
                    Text("today")
                        .pulseStyle(.rowSub)
                        .foregroundStyle(theme.inkSoft)
                }
                if model.hasSteps {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(Array(model.stepDays.enumerated()), id: \.element.id) { idx, day in
                            let isToday = idx == model.stepDays.count - 1
                            RoundedRectangle(cornerRadius: 3)
                                .fill(isToday ? theme.accent2 : theme.accent.opacity(0.6))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(CGFloat(model.stepBarFraction(day)) * 72, 3))
                        }
                    }
                    .frame(height: 72)
                    .accessibilityIdentifier("health.stepsChart")
                } else {
                    Text("No step data in the last 7 days.")
                        .pulseStyle(.rowSub)
                        .foregroundStyle(theme.inkSoft)
                }
            }
            .padding(theme.spacing[4])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        }
    }

    // MARK: - Bodyweight

    private var weightSection: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            eyebrow("BODYWEIGHT · KG")
            VStack(alignment: .leading, spacing: theme.spacing[3]) {
                if model.hasWeight {
                    Text(model.latestWeightDisplay)
                        .font(PulseFont.oswald("Oswald-Bold", size: 40))
                        .foregroundStyle(theme.ink)
                        .accessibilityIdentifier("health.latestWeight")
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(Array(model.weightHistory.enumerated()), id: \.element.id) { idx, s in
                            let isLast = idx == model.weightHistory.count - 1
                            RoundedRectangle(cornerRadius: 3)
                                .fill(isLast ? theme.accent2 : theme.accent.opacity(0.6))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(CGFloat(model.weightBarFraction(s)) * 72, 3))
                        }
                    }
                    .frame(height: 72)
                    .accessibilityIdentifier("health.weightChart")
                } else {
                    Text("No bodyweight in Apple Health yet. Log it in the Health app or with a connected scale.")
                        .pulseStyle(.rowSub)
                        .foregroundStyle(theme.inkSoft)
                }
            }
            .padding(theme.spacing[4])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        }
    }

    // MARK: - Workout export toggle

    private var syncSection: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            eyebrow("APPLE HEALTH")
            VStack(spacing: 0) {
                PreferenceToggleRow(label: "Sync workouts to Apple Health", isOn: Binding(
                    get: { model.workoutSyncEnabled },
                    set: { model.workoutSyncEnabled = $0 }))
                    .accessibilityIdentifier("health.toggle.syncWorkouts")
            }
            .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusCard)
                .stroke(theme.inkFaint, lineWidth: 1.5))
            Text("Finished workouts are saved to the Health app so they count toward your Activity rings.")
                .pulseStyle(.rowSub)
                .foregroundStyle(theme.inkSoft)
        }
    }

    // MARK: - Non-loaded states

    private var connectState: some View {
        VStack(spacing: theme.spacing[3]) {
            Text("Connect Apple Health")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(theme.ink)
            Text("Pull in your steps and bodyweight, and save workouts back to Health.")
                .pulseStyle(.rowSub)
                .foregroundStyle(theme.inkSoft)
                .multilineTextAlignment(.center)
            Button("Connect") { Task { await model.connect() } }
                .buttonStyle(PressableButtonStyle(variant: .primary, size: .sm))
                .accessibilityIdentifier("health.connect")
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .accessibilityIdentifier("health.needsAuth")
    }

    private var unavailableState: some View {
        VStack(spacing: theme.spacing[2]) {
            eyebrow("HEALTH UNAVAILABLE")
            Text("Apple Health isn't available on this device.")
                .pulseStyle(.rowSub)
                .foregroundStyle(theme.inkSoft)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .accessibilityIdentifier("health.unavailable")
    }

    private var errorState: some View {
        VStack(spacing: theme.spacing[2]) {
            Text("Couldn't read your Health data.")
                .font(.system(size: 15))
                .foregroundStyle(theme.ink)
            Button("Retry") { Task { await model.retry() } }
                .foregroundStyle(theme.accent)
                .accessibilityIdentifier("health.retry")
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .accessibilityIdentifier("health.error")
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text).pulseStyle(.eyebrow).foregroundStyle(theme.inkSoft)
    }
}

#Preview("Loaded") {
    NavigationStack { HealthView(health: MockHealthService()) }
        .environment(Theme())
}

#Preview("Needs auth") {
    NavigationStack { HealthView(health: MockHealthService(state: .notDetermined)) }
        .environment(Theme())
}

#Preview("Unavailable") {
    NavigationStack { HealthView(health: NoopHealthService()) }
        .environment(Theme())
}
