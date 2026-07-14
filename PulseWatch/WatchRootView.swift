import SwiftUI

struct WatchRootView: View {
    let model: WatchSessionModel

    var body: some View {
        switch model.snapshot.phase {
        case .active:
            WatchSetView(model: model)
        case .rest:
            WatchRestView(model: model)
        case .idle, .summary:
            WatchIdleView()
        }
    }
}

/// Compact heart-rate / calorie readout fed by the watch's own HealthKit
/// session (BAK-238). Renders nothing until the first sample lands, so the
/// set/rest layouts are untouched when Health access is denied or warming up.
struct WatchMetricsStrip: View {
    let metrics: WorkoutHealthMetrics

    var body: some View {
        if metrics.hasReadings {
            HStack(spacing: 10) {
                if let bpm = metrics.heartRateLabel {
                    reading(icon: "heart.fill", tint: .red, value: bpm)
                }
                if let cal = metrics.caloriesLabel {
                    reading(icon: "flame.fill", tint: .orange, value: cal)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func reading(icon: String, tint: Color, value: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.caption2).foregroundStyle(tint)
            Text(value).font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }
}

struct WatchIdleView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "iphone").font(.title2).foregroundStyle(.secondary)
            Text("Open Pulse on your phone to start a workout")
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding()
    }
}
