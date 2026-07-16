import SwiftUI

/// "Resume workout?" prompt shown at the top of the shell when a session was
/// recovered from disk after the app was terminated in the background (BAK-265).
///
/// The active flow used to live only in memory, so an iOS background kill dropped
/// the whole session. It's now snapshotted durably; on launch that snapshot is
/// surfaced here — a prompt rather than an automatic full-screen takeover, so a
/// stale session can be dismissed instead of forcing the user back into it.
struct ResumeWorkoutBanner: View {
    @Environment(Theme.self) private var theme
    let workoutName: String
    let startedAt: Date
    let loggedSetCount: Int
    let onResume: () -> Void
    let onDiscard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            HStack {
                Text("WORKOUT IN PROGRESS")
                    .pulseStyle(.eyebrow)
                    .foregroundStyle(theme.onAccent.opacity(0.8))
                Spacer()
                Button(action: onDiscard) {
                    Image(systemName: "xmark")
                        .pulseStyle(.iconSmall)
                        .foregroundStyle(theme.onAccent.opacity(0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Discard workout")
                .accessibilityIdentifier("resume.discard")
            }
            Text(workoutName)
                .pulseStyle(.rowTitle)
                .foregroundStyle(theme.onAccent)
            Text(subline)
                .pulseStyle(.monoLabel)
                .foregroundStyle(theme.onAccent.opacity(0.8))
            Button(action: onResume) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").pulseStyle(.iconSmall)
                    Text("Resume workout").pulseStyle(.captionEmphasis)
                    Spacer()
                    Image(systemName: "arrow.right").pulseStyle(.iconSmall)
                }
                .foregroundStyle(theme.accent)
                .padding(theme.spacing[2])
                .frame(maxWidth: .infinity)
                .background(theme.onAccent, in: RoundedRectangle(cornerRadius: theme.radiusChip))
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("resume.resume")
        }
        .padding(theme.spacing[3])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.accent, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        .padding(.horizontal, theme.spacing[3])
        .accessibilityIdentifier("resumeWorkoutBanner")
    }

    /// "Started 25 min ago · 6 sets logged" — grounds the prompt so the user knows
    /// which session it is and how much work is at stake before resuming.
    private var subline: String {
        let mins = max(0, Int(Date.now.timeIntervalSince(startedAt) / 60))
        let time = mins < 1 ? "just now" : "\(mins) min ago"
        let sets = loggedSetCount == 1 ? "1 set logged" : "\(loggedSetCount) sets logged"
        return "Started \(time) · \(sets)"
    }
}

#Preview {
    ResumeWorkoutBanner(workoutName: "Push Day", startedAt: .now.addingTimeInterval(-1500),
                        loggedSetCount: 6, onResume: {}, onDiscard: {})
        .environment(Theme())
}
