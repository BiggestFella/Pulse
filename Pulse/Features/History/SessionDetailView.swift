import SwiftUI

struct SessionDetailView: View {
    @Environment(Theme.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.weightUnit) private var weightUnit
    @State private var model: SessionDetailModel

    @State private var editingSets = false
    @State private var showSetOrder: Bool?

    init(model: SessionDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[3]) {
            topBar
            content
        }
        .padding(.horizontal, theme.spacing[5])
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.bg.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .sheet(isPresented: $editingSets) {
            LoggedSetEditor(sets: { model.performedSets }, knownExercises: { model.receiptExercises },
                            machineName: model.receiptMachineName, units: weightUnit,
                            catalog: model.correctionCatalog, machines: model.correctionMachines,
                            save: { set, exercise in try await model.correctSet(set, exercise: exercise) })
        }
        .task {
            model.units = weightUnit   // weight/volume strings display-convert (BAK-239)
            await model.load()
        }
    }

    private var topBar: some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left").foregroundStyle(theme.ink)
            }
            .accessibilityIdentifier("session.back")
            Spacer()
            StatLabel(model.session?.dateEyebrow ?? "SESSION")
            Spacer()
            Image(systemName: "ellipsis")
                .foregroundStyle(theme.inkSoft)
                .accessibilityIdentifier("session.overflow")   // inert per product decision
        }
        .padding(.top, theme.spacing[3])
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 200)
                .accessibilityIdentifier("session.loading")
        case .error:
            errorState
        case .loaded:
            if let session = model.session { loaded(session) }
        }
    }

    @ViewBuilder private func loaded(_ session: SessionDetailModel.Detail) -> some View {
        VStack(alignment: .leading, spacing: theme.spacing[3]) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name)
                    .pulseStyle(.h1)
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("session.h1")
                Text(session.subLine)
                    .pulseStyle(.caption)
                    .foregroundStyle(theme.inkSoft)
                    .accessibilityIdentifier("session.subline")
            }

            statBoxes(session)

            HStack {
                Menu {
                    Button("Performed order") { showSetOrder = true }
                    Button("Exercise summary") { showSetOrder = false }
                } label: { Label("LOG", systemImage: "chevron.down").pulseStyle(.monoLabel) }
                Spacer()
                Button("View / correct sets") { editingSets = true }
                    .pulseStyle(.captionEmphasis).accessibilityIdentifier("session.editSets")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing[1]) {
                    if showSetOrder ?? model.performedSets.contains(where: { $0.templateOrder != nil || $0.partialReps != nil }) {
                        ForEach(Array(model.performedSets.enumerated()), id: \.element.id) { index, set in
                            let row = SessionDetailModel.LogRow(
                                id: set.id.uuidString,
                                name: model.receiptExercises.first { $0.id == set.exerciseID }?.name ?? "Exercise",
                                detail: set.performanceLabel(units: weightUnit,
                                    exercise: model.receiptExercises.first { $0.id == set.exerciseID },
                                    machineName: model.receiptMachineName(set)),
                                volumeLabel: WeightFormat.volume(WorkoutAnalytics.setVolume(set), unit: weightUnit),
                                hasPR: false)
                            LogRowView(index: index + 1, row: row)
                        }
                    } else {
                        ForEach(Array(session.log.enumerated()), id: \.element.id) { index, row in
                            LogRowView(index: index + 1, row: row)
                        }
                    }
                }
            }

            footer
        }
    }

    private func statBoxes(_ session: SessionDetailModel.Detail) -> some View {
        HStack(spacing: theme.spacing[1]) {
            StatBox(label: "VOLUME", value: session.volumeLabel,
                    unit: session.volumeUnit.isEmpty ? nil : session.volumeUnit,
                    sub: weightUnit.suffix, accent: false)
                .accessibilityIdentifier("session.volumeBox")
            StatBox(label: "PR", value: model.prValueLabel, unit: nil,
                    sub: model.prSubLabel, accent: model.prIsAccent)
                .accessibilityIdentifier("session.prBox")
        }
    }

    private var footer: some View {
        HStack(spacing: theme.spacing[2]) {
            Button("Duplicate") { model.duplicate() }
                .buttonStyle(PressableButtonStyle(variant: .secondary, size: .sm))
                .accessibilityIdentifier("session.duplicate")
            Button("Repeat workout →") { model.repeatWorkout() }
                .buttonStyle(PressableButtonStyle(variant: .primary, size: .sm))
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("session.repeat")
        }
    }

    private var errorState: some View {
        VStack(spacing: theme.spacing[2]) {
            Text("Couldn't load this session.")
                .pulseStyle(.sub)
                .foregroundStyle(theme.ink)
            Button("Retry") { Task { await model.retry() } }
                .pulseStyle(.rowName)
                .foregroundStyle(theme.accent)
                .accessibilityIdentifier("session.retry")
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .accessibilityIdentifier("session.error")
    }
}

/// Two-line stat box. `accent == true` draws the accent-bordered PR variant.
struct StatBox: View {
    let label: String
    let value: String
    var unit: String?
    let sub: String
    var accent: Bool
    @Environment(Theme.self) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[0]) {
            StatLabel(label, color: accent ? theme.accent2 : nil)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .pulseStyle(.numeralLG)
                    .foregroundStyle(accent ? theme.accent : theme.ink)
                if let unit {
                    Text(unit)
                        .pulseStyle(.microEmphasis)
                        .foregroundStyle(theme.ink.opacity(0.6))
                }
            }
            StatLabel(sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(theme.spacing[3])
        .background(
            RoundedRectangle(cornerRadius: theme.radiusCard)
                .fill(theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radiusCard)
                        .stroke(theme.accent, lineWidth: accent ? 2 : 0)))
    }
}

/// One numbered LOG row: index badge · name/detail · optional PR · volume figure.
private struct LogRowView: View {
    @Environment(Theme.self) private var theme
    let index: Int
    let row: SessionDetailModel.LogRow

    var body: some View {
        HStack(spacing: theme.spacing[2]) {
            Text("\(index)")
                .pulseStyle(.monoBadge)
                .foregroundStyle(theme.onAccent)
                .frame(width: 20, height: 20)
                .background(theme.accent, in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .pulseStyle(.captionEmphasis)
                    .foregroundStyle(theme.ink)
                Text(row.detail.uppercased())
                    .pulseStyle(.monoBadge)
                    .foregroundStyle(theme.inkSoft)
            }
            Spacer()
            if row.hasPR { PrBadge() }
            Text(row.volumeLabel)
                .pulseStyle(.rowName)
                .foregroundStyle(theme.ink)
        }
        .padding(.vertical, theme.spacing[2])
        .padding(.horizontal, theme.spacing[3])
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
    }
}

#Preview("Loaded") {
    let store = MockStore()
    let id = store.sessions.sorted { $0.startedAt > $1.startedAt }.first!.id
    return NavigationStack {
        SessionDetailView(model: SessionDetailModel(
            sessionID: id,
            sessionRepo: InMemorySessionRepository(store: store),
            workoutRepo: InMemoryWorkoutRepository(store: store),
            programRepo: InMemoryProgramRepository(store: store),
            exerciseRepo: InMemoryExerciseRepository(store: store)))
    }
    .environment(Theme())
}
