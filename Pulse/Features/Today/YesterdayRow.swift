import SwiftUI

/// Tappable recap of the most recent prior session → pushes Session Detail (stub).
struct YesterdayRow: View {
    @Environment(Theme.self) private var theme
    let recap: SessionRecap
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack {
                VStack(alignment: .leading, spacing: theme.spacing[0]) {
                    Text(recap.name)
                        .pulseStyle(.rowTitle)
                        .foregroundStyle(theme.ink)
                    Text(recap.subline)
                        .pulseStyle(.captionEmphasis)
                        .foregroundStyle(theme.inkSoft)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(theme.inkSoft)
            }
            .padding(theme.spacing[4])
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .opacity(0.85)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("today.yesterday")
    }
}

#Preview {
    @Previewable @State var theme = Theme()
    return YesterdayRow(recap: TodaySnapshot.sampleRecap, onTap: {})
        .padding().background(theme.bg).environment(theme)
}
