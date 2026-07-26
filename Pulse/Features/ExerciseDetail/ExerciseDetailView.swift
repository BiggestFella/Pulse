import SwiftUI

/// Read-only Exercise Detail screen (`exdetail:<id>`). Header + variation pills,
/// a Personal Best accent card, a ranged e1RM trend chart (BAK-240), a 4-bar
/// volume mini-chart, and the last-4 session rows. All color/spacing/radii/type
/// from `Theme`/`PulseFont`.
struct ExerciseDetailView: View {
    @Environment(Theme.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.weightUnit) private var weightUnit
    @State private var model: ExerciseDetailModel
    @State private var showsCalculator = false
    @State private var editorIntent: ExerciseEditorIntent?

    init(exerciseID: Exercise.ID,
         exerciseRepo: any ExerciseRepository,
         sessionRepo: any SessionRepository,
         prRepo: any PRRepository,
         statsRepo: any StatsRepository) {
        _model = State(initialValue: ExerciseDetailModel(
            exerciseID: exerciseID,
            exerciseRepo: exerciseRepo,
            sessionRepo: sessionRepo,
            prRepo: prRepo,
            statsRepo: statsRepo))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spacing[3]) {
                header
                if model.showsVariationPills { variationPills }
                notesSection
                content
            }
            .padding(.horizontal, theme.spacing[5])
            .padding(.top, theme.spacing[2])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bg.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").foregroundStyle(theme.ink)
                }
                .accessibilityIdentifier("exdetail.back")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("1RM") { showsCalculator = true }
                    .pulseStyle(.monoChip)
                    .foregroundStyle(theme.accent)
                    .accessibilityIdentifier("exdetail.calc")
            }
            ToolbarItem(placement: .topBarTrailing) { actionsMenu }
        }
        .task { await model.load() }
        .sheet(item: $editorIntent) { intent in
            // `catalog: []` is deliberate: the duplicate-name warning only
            // applies to `.create`, and this screen never creates.
            ExerciseEditorView(
                model: ExerciseEditorModel(intent: intent,
                                           repo: model.editorRepository,
                                           catalog: []),
                onSaved: { _ in
                    editorIntent = nil
                    Task { await model.load() }
                },
                onArchived: { editorIntent = nil; dismiss() },
                onCancel: { editorIntent = nil })
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .environment(theme)
        }
        .pulseSheet(isPresented: $showsCalculator, eyebrow: "WHAT-IF", title: "1RM calculator.") {
            if let pb = model.personalBest {
                OneRepMaxCalculatorSheet(weight: pb.topWeight, reps: pb.reps, unit: weightUnit)
            } else {
                OneRepMaxCalculatorSheet(unit: weightUnit)
            }
        }
    }

    // MARK: - Actions menu

    /// "Add variation" works on any exercise, curated included — variations and
    /// notes are stored per-user. "Edit exercise" (which is also where Archive
    /// lives) is only offered for the user's own: `.edit` is invalid for a
    /// curated row and this view never constructs one for it.
    private var actionsMenu: some View {
        Menu {
            if let exercise = model.exercise {
                Button("Add variation") { editorIntent = .addVariation(to: exercise) }
                    .accessibilityIdentifier("exdetail.addVariation")
                if model.canEditExercise {
                    Button("Edit exercise") { editorIntent = .edit(exercise) }
                        .accessibilityIdentifier("exdetail.edit")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(theme.ink)
        }
        .disabled(model.exercise == nil)
        .accessibilityIdentifier("exdetail.menu")
    }

    // MARK: - Notes

    /// The signed-in user's private note, edited inside the editor. Rendered
    /// above the history so a setup cue is the first thing read.
    @ViewBuilder private var notesSection: some View {
        if let notes = model.exercise?.notes,
           !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: theme.spacing[1]) {
                Text("NOTES").pulseStyle(.eyebrow).foregroundStyle(theme.inkSoft)
                Text(notes).pulseStyle(.body).foregroundStyle(theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exdetail.notes")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(theme.spacing[3])
            .overlay(RoundedRectangle(cornerRadius: theme.radiusChip)
                .strokeBorder(theme.inkFaint, lineWidth: 1.5))
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: theme.spacing[0]) {
            Text(model.eyebrowText)
                .pulseStyle(.eyebrow)
                .foregroundStyle(theme.inkSoft)
                .accessibilityIdentifier("exdetail.eyebrow")
            Text("\(model.exercise?.name ?? "Exercise").")
                .pulseStyle(.h1)
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exdetail.title")
        }
    }

    // MARK: - Variation pills

    private var variationPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacing[1]) {
                ForEach(Array(model.variations.enumerated()), id: \.element.id) { index, option in
                    let selected = index == model.selectedVariationIndex
                    Button { model.selectVariation(index) } label: {
                        Text(option.label)
                            .pulseStyle(.rowSub)
                            .foregroundStyle(selected ? theme.onAccent : theme.inkSoft)
                            .padding(.horizontal, theme.spacing[3])
                            .padding(.vertical, theme.spacing[1])
                            .background(selected ? theme.accent : .clear,
                                        in: RoundedRectangle(cornerRadius: theme.radiusPill))
                            .overlay(
                                RoundedRectangle(cornerRadius: theme.radiusPill)
                                    .strokeBorder(selected ? .clear : theme.inkFaint, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("exdetail.pill.\(option.label)")
                }
            }
        }
        .accessibilityIdentifier("exdetail.variationPills")
    }

    // MARK: - Content (phase switch)

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 160)
                .accessibilityIdentifier("exdetail.loading")
        case .error(let message):
            VStack(spacing: theme.spacing[2]) {
                Text(message)
                    .pulseStyle(.sub)
                    .foregroundStyle(theme.ink)
                    .multilineTextAlignment(.center)
                Button("Retry") { Task { await model.retry() } }
                    .pulseStyle(.rowName)
                    .foregroundStyle(theme.accent)
                    .accessibilityIdentifier("exdetail.retry")
            }
            .frame(maxWidth: .infinity, minHeight: 160)
            .accessibilityIdentifier("exdetail.error")
        case .empty:
            if model.showsPersonalBest { personalBestCard }
            emptyState
        case .loaded:
            if model.showsPersonalBest { personalBestCard }
            e1rmTrendSection
            volumeChart
            sessionsList
        }
    }

    private var emptyState: some View {
        Text("No sessions logged yet")
            .pulseStyle(.sub)
            .foregroundStyle(theme.inkSoft)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, theme.spacing[6])
            .accessibilityIdentifier("exdetail.empty")
    }

    // MARK: - Personal Best card

    @ViewBuilder private var personalBestCard: some View {
        if let pb = model.personalBest {
            // On the accent-filled card all small highlight text uses `onAccent`,
            // never `accent2` (design rule).
            VStack(alignment: .leading, spacing: theme.spacing[1]) {
                Lockup(value: WeightFormat.numeral(pb.topWeight, unit: weightUnit),
                       top: "PERSONAL BEST",
                       bottom: "\(weightUnit.suffix) ·\ntop set.",
                       size: 72,
                       topColor: theme.onAccent.opacity(0.85))
                Text("EST. 1RM · \(WeightFormat.weight(pb.estimatedOneRepMax, unit: weightUnit))")
                    .pulseStyle(.eyebrow)
                    .foregroundStyle(theme.onAccent.opacity(0.85))
                    .accessibilityIdentifier("exdetail.pb.est1rm")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(theme.spacing[5])
            .background(theme.accent, in: RoundedRectangle(cornerRadius: theme.radiusCard))
            .overlay(alignment: .topTrailing) {
                Text(SessionDateLabel.weekday(pb.date))
                    .pulseStyle(.rowSub)
                    .foregroundStyle(theme.onAccent)
                    .padding(theme.spacing[4])
            }
            .accessibilityIdentifier("exdetail.pbCard")
        }
    }

    // MARK: - e1RM trend (BAK-240)

    private var e1rmTrendSection: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            HStack(alignment: .firstTextBaseline) {
                Text("EST. 1RM TREND")
                    .pulseStyle(.eyebrow)
                    .foregroundStyle(theme.inkSoft)
                Spacer()
                if let delta = model.e1rmDeltaText {
                    Text(delta)
                        .pulseStyle(.eyebrow)
                        .foregroundStyle(theme.accent2)
                        .accessibilityIdentifier("exdetail.e1rm.delta")
                }
            }
            if model.showsE1RMChart {
                // PR sessions (new best e1RM within the range) get the accent2 bar.
                MiniBarChart(fractions: model.e1rmChartFractions,
                             height: 56,
                             emphasizedIndices: model.e1rmPRIndices)
                    .accessibilityIdentifier("exdetail.e1rmChart")
                if let latest = model.latestE1RM {
                    Text("LATEST · \(WeightFormat.weight(latest, unit: weightUnit).uppercased())")
                        .pulseStyle(.eyebrow)
                        .foregroundStyle(theme.inkSoft)
                        .accessibilityIdentifier("exdetail.e1rm.latest")
                }
            } else {
                Text("Not enough sessions in this range")
                    .pulseStyle(.sub)
                    .foregroundStyle(theme.inkSoft)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, theme.spacing[3])
                    .accessibilityIdentifier("exdetail.e1rm.empty")
            }
            e1rmRangeChips
        }
        // `.contain` keeps the section queryable by its own id while leaving the
        // chart / delta / empty placeholder / range chips individually
        // addressable — without it SwiftUI propagates the container id onto the
        // children, clobbering their identifiers (BAK-25).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exdetail.e1rmTrend")
    }

    /// Same chip row pattern as Stats (`FilterChip` + `StatRange.displayOrder`).
    private var e1rmRangeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacing[1]) {
                ForEach(StatRange.displayOrder, id: \.self) { range in
                    FilterChip(label: range.chipLabel, isOn: range == model.e1rmRange) {
                        Task { await model.selectE1RMRange(range) }
                    }
                    .accessibilityIdentifier("exdetail.range.\(range.chipLabel)")
                }
            }
        }
    }

    // MARK: - Volume chart

    private var volumeChart: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            Text("VOLUME · LAST 4").pulseStyle(.eyebrow).foregroundStyle(theme.inkSoft)
            HStack(alignment: .bottom, spacing: theme.spacing[1]) {
                let ordered = Array(model.sessions.reversed())   // oldest → newest
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, session in
                    let isLast = index == ordered.count - 1
                    let height = max(8, session.volume / model.maxVolume * 48)
                    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                        .fill(isLast ? theme.accent2 : theme.accent.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                }
            }
            .frame(height: 56, alignment: .bottom)
            .accessibilityIdentifier("exdetail.volumeChart")
        }
    }

    // MARK: - Sessions list

    private var sessionsList: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            Text("LAST 4 SESSIONS").pulseStyle(.eyebrow).foregroundStyle(theme.inkSoft)
            ForEach(Array(model.sessions.enumerated()), id: \.element.id) { index, session in
                sessionRow(session, first: index == 0)
            }
        }
        .accessibilityIdentifier("exdetail.sessionsList")
    }

    private func sessionRow(_ session: ExerciseSessionSummary, first: Bool) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SessionDateLabel.row(session.date))
                    .pulseStyle(.rowName)
                    .foregroundStyle(theme.ink)
                Text(session.repLine.isEmpty ? "—" : "\(session.repLine) REPS")
                    .pulseStyle(.rowSub)
                    .foregroundStyle(theme.inkSoft)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.topWeight > 0 ? WeightFormat.numeral(session.topWeight, unit: weightUnit) : "BW")
                    .font(PulseFont.oswald("Oswald-Bold", size: 20))
                    .foregroundStyle(first ? theme.accent : theme.ink)
                Text("\(WeightFormat.volume(session.volume, unit: weightUnit)) VOL")
                    .pulseStyle(.rowSub)
                    .foregroundStyle(theme.inkSoft)
            }
        }
        .padding(theme.spacing[3])
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusCard)
                .strokeBorder(first ? theme.accent : theme.inkFaint, lineWidth: first ? 2 : 1.5))
    }
}

#Preview("Loaded — Bench") {
    let store = MockStore()
    let bench = store.exercises.first { $0.name == "Bench Press" }!
    return NavigationStack {
        ExerciseDetailView(exerciseID: bench.id,
                           exerciseRepo: InMemoryExerciseRepository(store: store),
                           sessionRepo: InMemorySessionRepository(store: store),
                           prRepo: InMemoryPRRepository(store: store),
                           statsRepo: InMemoryStatsRepository(store: store))
    }
    .environment(Theme())
}

#Preview("Empty history") {
    let store = MockStore()
    let lonely = Exercise(name: "Incline DB Press", muscleGroup: "Chest",
                          variations: [], defaultVariationID: nil)
    store.exercises.append(lonely)
    return NavigationStack {
        ExerciseDetailView(exerciseID: lonely.id,
                           exerciseRepo: InMemoryExerciseRepository(store: store),
                           sessionRepo: InMemorySessionRepository(store: store),
                           prRepo: InMemoryPRRepository(store: store),
                           statsRepo: InMemoryStatsRepository(store: store))
    }
    .environment(Theme())
}
