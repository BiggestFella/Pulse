import SwiftUI

/// The hero card. When `card == nil` (rest/empty day) it renders the rest
/// treatment with no Start button (AC #10).
struct TodayHeroCard: View {
    @Environment(Theme.self) private var theme
    let card: TodayWorkoutCard?
    var doneToday = false
    let onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[4]) {
            if let card {
                Eyebrow(card.eyebrow, emphasis: 0.85)
                    .foregroundStyle(theme.onAccent.opacity(0.85))
                lockup(card)
                footer(card)
            } else {
                Eyebrow(doneToday ? "TODAY · LOGGED" : "TODAY · REST DAY", emphasis: 0.85)
                    .foregroundStyle(theme.onAccent.opacity(0.85))
                Text(doneToday ? "Workout logged." : "Rest day.")
                    .pulseStyle(.h2)
                    .foregroundStyle(theme.onAccent)
                Text(doneToday ? "Your completed session is in History." : "No workout scheduled — recover and come back tomorrow.")
                    .pulseStyle(.sub)
                    .foregroundStyle(theme.onAccent.opacity(0.85))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(theme.spacing[5])
        .background(theme.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)   // expose child ids (start/name) instead of shadowing them
        .accessibilityIdentifier("today.hero")
    }

    private func lockup(_ card: TodayWorkoutCard) -> some View {
        HStack(alignment: .top, spacing: theme.spacing[4]) {
            PosterNumeral(value: card.exerciseCount, size: 72, color: theme.onAccent)
            VStack(alignment: .leading, spacing: theme.spacing[0]) {
                Eyebrow(card.dayLabel, emphasis: 0.85)
                    .foregroundStyle(theme.onAccent.opacity(0.85))
                Text(card.name)
                    .pulseStyle(.h2)
                    .foregroundStyle(theme.onAccent)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.hero.name")
            }
        }
    }

    private func footer(_ card: TodayWorkoutCard) -> some View {
        HStack(alignment: .center) {
            Eyebrow(card.footerEyebrow, emphasis: 0.85)
                .foregroundStyle(theme.onAccent.opacity(0.85))
            Spacer()
            Button(action: onStart) {
                HStack(spacing: 6) {
                    Text("Start").pulseStyle(.rowName)
                    Image(systemName: "arrow.right")
                }
                .foregroundStyle(theme.bg)
                .padding(.horizontal, theme.spacing[4]).padding(.vertical, theme.spacing[1])
                .background(theme.ink, in: RoundedRectangle(cornerRadius: theme.radiusPill))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusPill).strokeBorder(theme.ink, lineWidth: 2))
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("today.hero.start")
        }
    }
}

#Preview("Workout") {
    @Previewable @State var theme = Theme()
    TodayHeroCard(card: TodaySnapshot.sampleCard, onStart: {})
        .padding().background(theme.bg).environment(theme)
}

#Preview("Rest day") {
    @Previewable @State var theme = Theme()
    TodayHeroCard(card: nil, onStart: {})
        .padding().background(theme.bg).environment(theme)
}
