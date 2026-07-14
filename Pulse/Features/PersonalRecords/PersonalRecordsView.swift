import SwiftUI

struct PersonalRecordsView: View {
    @Environment(Theme.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.weightUnit) private var weightUnit
    @State private var model: PersonalRecordsModel
    @State private var showsCalculator = false

    init(prRepo: any PRRepository, exerciseRepo: any ExerciseRepository) {
        _model = State(initialValue: PersonalRecordsModel(prRepo: prRepo, exerciseRepo: exerciseRepo))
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
        .task { await model.load() }
        .pulseSheet(isPresented: $showsCalculator, eyebrow: "WHAT-IF", title: "1RM calculator.") {
            if let hero = model.hero {
                OneRepMaxCalculatorSheet(weight: hero.weight, reps: hero.reps, unit: weightUnit)
            } else {
                OneRepMaxCalculatorSheet(unit: weightUnit)
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left").foregroundStyle(theme.ink)
            }
            .accessibilityIdentifier("pr.back")
            Spacer()
            StatLabel("PERSONAL RECORDS")
            Spacer()
            Button("1RM") { showsCalculator = true }
                .pulseStyle(.monoChip)
                .foregroundStyle(theme.accent)
                .accessibilityIdentifier("pr.calc")
        }
        .padding(.top, theme.spacing[3])
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 200)
                .accessibilityIdentifier("pr.loading")
        case .error:
            errorState
        case .empty:
            emptyState
        case .loaded:
            loaded
        }
    }

    private var loaded: some View {
        VStack(alignment: .leading, spacing: theme.spacing[3]) {
            header
            chipRow
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing[1]) {
                    if let hero = model.hero { heroCard(hero) }
                    if model.filtered.isEmpty { filterEmptyState } else { grid }
                }
                .padding(.top, theme.spacing[1])
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("PRs.")
                .pulseStyle(.h1)
                .foregroundStyle(theme.ink)
                .accessibilityIdentifier("pr.h1")
            Text("\(model.trackedCount) lifts tracked · \(model.freshThisMonthCount) new this month")
                .pulseStyle(.caption)
                .foregroundStyle(theme.inkSoft)
                .accessibilityIdentifier("pr.subline")
        }
    }

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacing[1]) {
                FilterChip(label: "All", isOn: model.selectedMuscle == nil) { model.select(nil) }
                    .accessibilityIdentifier("pr.chip.All")
                ForEach(model.muscleFilters, id: \.self) { muscle in
                    FilterChip(label: muscle, isOn: model.selectedMuscle == muscle) { model.select(muscle) }
                        .accessibilityIdentifier("pr.chip.\(muscle)")
                }
            }
        }
    }

    private func heroCard(_ pr: PersonalRecordsModel.Item) -> some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            HStack(alignment: .top) {
                if pr.isFresh {
                    Text("NEW · \(relativeDate(pr.achievedAt))".uppercased())
                        .pulseStyle(.monoBadge)
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, theme.spacing[1])
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.onAccent))
                        .accessibilityIdentifier("pr.hero.newPill")
                }
                Spacer()
                StatLabel(pr.muscleGroup, color: theme.onAccent.opacity(0.85))
            }
            Text(pr.exerciseName)
                .pulseStyle(.sectionTitle)
                .foregroundStyle(theme.onAccent)
                .accessibilityIdentifier("pr.hero.name")
            HStack(alignment: .firstTextBaseline, spacing: theme.spacing[4]) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(numeral(pr.weight))
                        .pulseStyle(.numeralXL)
                        .foregroundStyle(theme.onAccent)
                    Text(unitSuffix)
                        .pulseStyle(.rowName)
                        .foregroundStyle(theme.onAccent.opacity(0.85))
                }
                // Per the design, the rep numeral is an intentional accent-2 figure
                // (not "small highlight text") even on the accent card.
                Text("×\(pr.reps)")
                    .pulseStyle(.numeralLG)
                    .foregroundStyle(theme.accent2)
            }
            Text("EST. 1RM · \(WeightFormat.weight(pr.estimatedOneRepMax, unit: weightUnit))")
                .pulseStyle(.eyebrow)
                .foregroundStyle(theme.onAccent.opacity(0.85))
                .accessibilityIdentifier("pr.hero.est1rm")
        }
        .padding(theme.spacing[5])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: theme.radiusCard).fill(theme.accent))
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: theme.spacing[1]),
                            GridItem(.flexible(), spacing: theme.spacing[1])],
                  spacing: theme.spacing[1]) {
            ForEach(model.gridRecords) { pr in gridCard(pr) }
        }
    }

    private func gridCard(_ pr: PersonalRecordsModel.Item) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                StatLabel(pr.muscleGroup)
                Spacer()
                if pr.isFresh { StatLabel("New", color: theme.accent2) }
            }
            Text(pr.exerciseName)
                .pulseStyle(.captionEmphasis)
                .foregroundStyle(theme.ink)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: theme.spacing[2]) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(numeral(pr.weight))
                        .pulseStyle(.numeralMD)
                        .foregroundStyle(theme.ink)
                    Text(unitSuffix)
                        .pulseStyle(.microEmphasis)
                        .foregroundStyle(theme.inkSoft)
                }
                Text("×\(pr.reps)")
                    .pulseStyle(.rowName)
                    .foregroundStyle(theme.accent2)
            }
            Text("EST. 1RM · \(WeightFormat.weight(pr.estimatedOneRepMax, unit: weightUnit))")
                .pulseStyle(.eyebrow)
                .foregroundStyle(theme.inkSoft)
                .accessibilityIdentifier("pr.grid.est1rm")
            StatLabel(relativeDate(pr.achievedAt))
        }
        .padding(.horizontal, theme.spacing[4])
        .padding(.vertical, theme.spacing[3])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: theme.radiusCard)
            .stroke(pr.isFresh ? theme.accent2 : theme.inkFaint, lineWidth: pr.isFresh ? 2 : 1.5))
    }

    private var emptyState: some View {
        VStack(spacing: theme.spacing[2]) {
            Text("No personal records yet")
                .pulseStyle(.sectionTitle)
                .foregroundStyle(theme.ink)
            Text("Log a few working sets and your bests will show up here.")
                .pulseStyle(.caption)
                .foregroundStyle(theme.inkSoft)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .accessibilityIdentifier("pr.empty")
    }

    private var filterEmptyState: some View {
        Text("No PRs for \(model.selectedMuscle ?? "") yet")
            .pulseStyle(.caption)
            .foregroundStyle(theme.inkSoft)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, theme.spacing[6])
            .accessibilityIdentifier("pr.filterEmpty")
    }

    private var errorState: some View {
        VStack(spacing: theme.spacing[2]) {
            Text("Couldn't load your records.")
                .pulseStyle(.sub)
                .foregroundStyle(theme.ink)
            Button("Retry") { Task { await model.retry() } }
                .pulseStyle(.rowName)
                .foregroundStyle(theme.accent)
                .accessibilityIdentifier("pr.retry")
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .accessibilityIdentifier("pr.error")
    }

    /// Big numeral without a trailing ".0" — converted to the display unit;
    /// stored PR weights stay canonical kg (BAK-239).
    private func numeral(_ w: Double) -> String {
        WeightFormat.numeral(w, unit: weightUnit)
    }
    private var unitSuffix: String { weightUnit.suffix }

    private static let relFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .abbreviated; return f
    }()
    private func relativeDate(_ date: Date) -> String {
        Self.relFormatter.localizedString(for: date, relativeTo: Date())
    }
}

#Preview("Loaded") {
    NavigationStack {
        PersonalRecordsView(prRepo: InMemoryPRRepository(store: MockStore()),
                            exerciseRepo: InMemoryExerciseRepository(store: MockStore()))
    }
    .environment(Theme())
}

#Preview("Empty") {
    NavigationStack {
        PersonalRecordsView(prRepo: InMemoryPRRepository(store: MockStore(seeded: false)),
                            exerciseRepo: InMemoryExerciseRepository(store: MockStore(seeded: false)))
    }
    .environment(Theme())
}
