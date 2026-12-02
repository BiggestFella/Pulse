import SwiftUI

struct SummaryView: View {
    let model: ActiveWorkoutModel
    @State private var countShortenedSession = false
    @Environment(Theme.self) private var theme

    var body: some View {
        let s = model.summary
        VStack(alignment: .leading, spacing: theme.spacing[3]) {
            Text("WORKOUT COMPLETE · \(dateString)")
                .pulseStyle(.monoBody)
                .foregroundStyle(theme.inkSoft)
            Text(model.workout.name + ".")
                .font(.largeTitle.bold()).foregroundStyle(theme.ink)
            Text("Day \(model.workout.order + 1) · program")
                .font(.subheadline).foregroundStyle(theme.inkSoft)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                statBox("VOLUME", value: WeightFormat.volume(s.totalVolume, unit: model.units),
                        sub: "\(model.units.suffix) total")
                statBox("TIME", value: "\(s.elapsedMinutes)", sub: "min elapsed")
                statBox("SETS", value: "\(s.completedSets)/\(s.totalSets)", sub: "complete", dim: true)
                statBox("PR", value: "+\(s.prCount)", sub: "this session", accent: true)
            }

            if model.rotationWorkoutIDs.contains(model.workout.id),
               !model.loggedSets.isEmpty, model.loggedSets.count < model.steps.count {
                Toggle("Count shortened workout in rotation", isOn: Binding(
                    get: { model.finalizedRotationChoice ?? countShortenedSession },
                    set: { countShortenedSession = $0 }))
                    .pulseStyle(.rowName)
                    .foregroundStyle(theme.ink)
                    .disabled(model.saveState != .idle)
                    .accessibilityIdentifier("summary.countRotation")
            }

            Text("LOG")
                .pulseStyle(.monoBody).foregroundStyle(theme.inkSoft)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(model.logRows.enumerated()), id: \.element.id) { index, row in
                        HStack {
                            Text("\(index + 1)").pulseStyle(.captionEmphasis).foregroundStyle(theme.ink)
                                .frame(width: theme.spacing[6], height: theme.spacing[6])
                                .background(theme.surface2, in: Circle())
                            VStack(alignment: .leading) {
                                Text(row.name).font(.subheadline).foregroundStyle(theme.ink)
                                Text(row.summaryLine).pulseStyle(.monoLabel)
                                    .foregroundStyle(theme.inkSoft)
                            }
                            Spacer()
                            if row.isPR { Text("PR").font(.caption2.bold()).foregroundStyle(theme.accent2) }
                            Text(WeightFormat.volume(row.volume, unit: model.units))
                                .foregroundStyle(theme.ink)
                        }
                        .padding(theme.spacing[2])
                        .frame(maxWidth: .infinity)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
                    }
                }
            }

            if model.outstandingStepCount > 0 && model.saveState == .idle {
                Button("Resume outstanding work (\(model.outstandingStepCount) sets)") { model.resumeOutstanding() }
                    .pulseStyle(.captionEmphasis)
                    .accessibilityIdentifier("summary.resume")
            }

            // BAK-31: a failed save is visible and retryable — never silently dropped.
            if case .failed(let message) = model.saveState {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.accent2)
                    Text(message).font(.caption).foregroundStyle(theme.ink)
                    Spacer()
                }
                .padding(theme.spacing[2])
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface2, in: RoundedRectangle(cornerRadius: theme.radiusCard))
                .accessibilityIdentifier("summary.saveError")
            }

            // BAK-32: offline finish — the session is buffered on-device and will
            // sync when the connection returns. Calm (info), not an error.
            if model.saveState == .pendingSync {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "icloud.and.arrow.up").foregroundStyle(theme.accent)
                    Text("Saved on this device — will sync when you’re back online.")
                        .font(.caption).foregroundStyle(theme.ink)
                        .accessibilityIdentifier("summary.pendingSync")
                    Spacer()
                }
                .padding(theme.spacing[2])
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface2, in: RoundedRectangle(cornerRadius: theme.radiusCard))
            }

            HStack(spacing: 8) {
                Button("Edit log") { model.activeSheet = .editLog }
                    .buttonStyle(PressableButtonStyle(variant: .secondary, size: .md))
                    .disabled(model.saveState != .idle || model.loggedSets.isEmpty)
                Button(doneLabel) { Task { await save() } }
                    .buttonStyle(PressableButtonStyle(variant: .primary, size: .md))
                    .frame(maxWidth: .infinity)
                    .disabled(model.saveState == .saving)
                    .accessibilityIdentifier("summary.done")
            }
        }
        .padding(theme.spacing[5])
    }

    /// Done label tracks the save lifecycle (BAK-31).
    private var doneLabel: String {
        switch model.saveState {
        case .saving:  return "Saving…"
        case .failed:  return "Retry save"
        default:       return "Done →"
        }
    }

    /// First press saves; after a failure the same button retries the held
    /// session (preserving the logged sets + end time). Once a save has been
    /// buffered offline (`.pendingSync`), Done just tears the takeover down — the
    /// session is safe on-device and the Today tab shows it pending sync (BAK-32).
    private func save() async {
        switch model.saveState {
        case .failed:      await model.retrySave()
        case .pendingSync: model.endWorkout()
        default:           await model.finishAndSave(countShortenedSession: countShortenedSession)
        }
    }

    private func statBox(_ label: String, value: String, sub: String,
                         dim: Bool = false, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).pulseStyle(.monoLabel).foregroundStyle(theme.inkSoft)
            Text(value).font(.title.bold())
                .foregroundStyle(dim ? theme.inkSoft : theme.ink)
            Text(sub).font(.caption2).foregroundStyle(theme.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(theme.spacing[2])
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusCard)
            .strokeBorder(accent ? theme.accent2 : .clear, lineWidth: 2))
    }

    // Volume renders via the canonical `WeightFormat.volume` (BAK-234) — the
    // local `volumeK` duplicate had divergent zero-handling ("0" vs "—").
    private var dateString: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"; return f.string(from: .now).uppercased()
    }
}

#Preview {
    let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                               historyRepo: MockHistoryRepository(),
                               sessionWriter: MockSessionWriter())
    m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
    m.logSet(reps: 12, weight: 100); m.afterRest(); m.logSet(reps: 10, weight: 110)
    return SummaryView(model: m).environment(Theme())
}
