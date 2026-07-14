import SwiftUI

/// Global "pending sync" indicator (BAK-32). Shown on the Today tab whenever the
/// offline buffer holds finished-but-unsynced sessions, so the state is visible
/// after the user leaves the summary. Tapping it retries the flush (including
/// quarantined hard-failed sessions — BAK-214); the connectivity monitor also
/// flushes the pending queue automatically on reconnect.
struct PendingSyncBanner: View {
    @Environment(Theme.self) private var theme
    let count: Int
    /// Sessions quarantined after a hard (permanent) sync failure (BAK-214).
    var failedCount: Int = 0
    let onTap: () async -> Void
    @State private var isFlushing = false

    var body: some View {
        Button {
            guard !isFlushing else { return }
            Task { isFlushing = true; await onTap(); isFlushing = false }
        } label: {
            HStack(spacing: 8) {
                if isFlushing {
                    ProgressView().tint(theme.onAccent)
                } else {
                    Image(systemName: "icloud.and.arrow.up").foregroundStyle(theme.onAccent)
                }
                Text(label)
                    .pulseStyle(.monoBody)
                    .foregroundStyle(theme.onAccent)
                Spacer()
                Text(isFlushing ? "SYNCING…" : "RETRY")
                    .pulseStyle(.monoLabelEmphasis)
                    .foregroundStyle(theme.onAccent.opacity(0.8))
            }
            .padding(theme.spacing[2])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.accent, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("today.pendingSync")
    }

    private var label: String {
        let pendingText = count == 1 ? "1 workout pending sync" : "\(count) workouts pending sync"
        guard failedCount > 0 else { return pendingText }
        let failedText = failedCount == 1
            ? "1 workout failed to sync" : "\(failedCount) workouts failed to sync"
        return count > 0 ? "\(failedText) · \(count) pending" : failedText
    }
}

/// One calm line shown while content is served from the offline read cache
/// (BAK-236) — a read hit the last synced snapshot instead of the network.
/// Purely informational (the decorators refresh automatically on the next
/// successful read), so unlike `PendingSyncBanner` it isn't tappable.
struct OfflineCopyBanner: View {
    @Environment(Theme.self) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash").foregroundStyle(theme.inkSoft)
            Text("Offline — showing your last synced copy")
                .pulseStyle(.monoBody)
                .foregroundStyle(theme.inkSoft)
            Spacer()
        }
        .padding(theme.spacing[2])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        .accessibilityIdentifier("today.offlineCopy")
    }
}
