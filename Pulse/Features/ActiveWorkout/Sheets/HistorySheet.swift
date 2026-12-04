import SwiftUI

/// Recent history for the current exercise while a workout is running. When the
/// exercise has 2+ variations, a pill row across the top switches which
/// variation's history you're viewing — seeded to the variation selected for the
/// workout, so the sheet opens on "how did this variation go last time".
struct HistorySheet: View {
    let model: ActiveWorkoutModel
    @Environment(Theme.self) private var theme
    /// All recent sessions' sets for the exercise, across variations — fetched
    /// once, then re-sectioned per pill in-memory (no repository round-trip on
    /// each tap).
    @State private var allGroups: [HistoricSetGroup] = []
    @State private var sessionLimit = 10
    @State private var loaded = false
    @State private var tagging: SessionSet.ID?
    @State private var tagError: String?
    /// nil until seeded to the workout-selected variation (`seedSelection`).
    /// Pills only show with 2+ variations, where every real selection is a
    /// non-nil id, so nil unambiguously means "not yet seeded".
    @State private var selectedVariationID: Variation.ID?

    private var exIdx: Int { model.currentStep.exIdx }
    private var variations: [Variation] { model.historyVariations(forExercise: exIdx) }
    private var showsPills: Bool { !variations.isEmpty }
    private var visibleSections: [HistorySheetSection] {
        HistorySheetGrouping.sections(allGroups, forVariation: selectedVariationID,
                                      filtered: showsPills && selectedVariationID != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            Text("RECENT")
                .pulseStyle(.monoBody)
                .foregroundStyle(theme.inkSoft)
                .accessibilityIdentifier("history.header")
            Text(model.displayName(forExercise: exIdx))
                .font(.title3.bold()).foregroundStyle(theme.ink)
            if showsPills { variationPills }
            if let tagError { Text(tagError).pulseStyle(.caption).foregroundStyle(theme.inkSoft) }
            if allGroups.count >= sessionLimit {
                Button("Show earlier sessions") { sessionLimit += 10 }
                    .pulseStyle(.captionEmphasis)
            }
            if loaded && visibleSections.isEmpty {
                emptyState
                Spacer()
            } else {
                setRows
            }
        }
        .padding(theme.spacing[5])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bg)
        .onAppear(perform: seedSelection)
        .task(id: sessionLimit) {
            let groups = await model.historyGroups(for: exIdx, limit: sessionLimit)
            guard !Task.isCancelled else { return }
            allGroups = groups
            loaded = true
        }
    }

    private var variationPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacing[1]) {
                Button("All") { selectedVariationID = nil }
                    .pulseStyle(.rowSub).foregroundStyle(theme.ink)
                    .accessibilityIdentifier("history.pill.all")
                ForEach(variations) { variation in
                    let selected = variation.id == selectedVariationID
                    Button { selectedVariationID = variation.id } label: {
                        Text(variation.name)
                            .pulseStyle(.rowSub)
                            .foregroundStyle(selected ? theme.onAccent : theme.inkSoft)
                            .padding(.horizontal, theme.spacing[3])
                            .padding(.vertical, theme.spacing[1])
                            .background(selected ? theme.accent : .clear,
                                        in: RoundedRectangle(cornerRadius: theme.radiusPill))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusPill)
                                .strokeBorder(selected ? .clear : theme.inkFaint, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("history.pill.\(variation.name)")
                }
            }
        }
        .accessibilityIdentifier("history.variationPills")
    }

    /// Scrollable: an exercise can carry many sessions' worth of sets (see
    /// `SessionHistory.sessionLimit`), which overflowed and clipped the sheet —
    /// header and all — when the rows sat directly in the outer VStack (BAK-312).
    private var setRows: some View {
        ScrollView {
            VStack(spacing: theme.spacing[2]) {
                ForEach(visibleSections) { section in
                    sessionRows(section)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// One prior session's rows: each shows the session's date, and the whole
    /// session shares a tint that alternates `surface` / `surface2` per visible
    /// session — so same-day sets read as one block at a glance (BAK-310).
    private func sessionRows(_ section: HistorySheetSection) -> some View {
        ForEach(Array(section.sets.enumerated()), id: \.offset) { i, s in
            let machines = model.machineOptions(forExercise: exIdx, variationID: s.variationID)
            HStack(spacing: theme.spacing[2]) {
                Text(s.loadConvention == .perHand ? "\(s.reps) / hand" : s.loadConvention == .perLeg ? "\(s.reps) / leg" : "\(s.reps) reps").foregroundStyle(theme.ink)
                Text(SessionDateLabel.row(section.date))
                    .pulseStyle(.rowSub)
                    .foregroundStyle(theme.inkSoft)
                // Machine tag (BAK-311) — accent2 is fine here (never on an
                // accent-filled card); archived machines still resolve.
                if let machineID = s.machineID,
                   let machineName = model.machineName(machineID, forExercise: exIdx) {
                    Text(machineName.uppercased())
                        .pulseStyle(.rowSub)
                        .foregroundStyle(theme.accent2)
                        .lineLimit(1)
                }
                if s.machineID == nil {
                    Menu {
                        ForEach(machines) { machine in
                            Button("\(machine.name) · \(machine.convention.label)") {
                                guard tagging == nil else { return }
                                tagging = s.id
                                Task {
                                    let success = await model.tagHistorySet(s, in: section.id, with: machine)
                                    allGroups = await model.historyGroups(for: exIdx, limit: sessionLimit)
                                    tagError = success ? nil : model.machineError
                                    tagging = nil
                                }
                            }
                        }
                    } label: {
                        Text("Untagged").pulseStyle(.rowSub)
                    }
                    .disabled(tagging != nil || machines.isEmpty)
                    .accessibilityLabel("Tag untagged set")
                }
                Spacer()
                Text(WeightFormat.weight(s.weight, unit: model.units))
                    .pulseStyle(.monoBody)
                    .foregroundStyle(theme.inkSoft)
            }
            .padding(theme.spacing[2])
            .frame(maxWidth: .infinity)
            .background(section.slot.isMultiple(of: 2) ? theme.surface : theme.surface2,
                        in: RoundedRectangle(cornerRadius: theme.radiusCard))
            // One element per row: VoiceOver reads "10 reps, MON · AUG 17, 55 kg"
            // as a unit, and the scrolling test addresses a row by position —
            // numbered continuously across sessions via `rowOffset` (BAK-312).
            .accessibilityElement(children: s.machineID == nil ? .contain : .combine)
            .accessibilityIdentifier("history.set.\(section.rowOffset + i)")
        }
    }

    private var emptyState: some View {
        Text(showsPills ? "No history for this variation yet." : "No history yet.")
            .pulseStyle(.sub)
            .foregroundStyle(theme.inkSoft)
            .padding(.vertical, theme.spacing[2])
            .accessibilityIdentifier("history.empty")
    }

    /// Seed the selected pill to the variation chosen for the workout (falling
    /// back to the first variation), so the sheet opens on the relevant history.
    private func seedSelection() {
        guard showsPills, selectedVariationID == nil else { return }
        selectedVariationID = model.displayedVariationID(forExercise: exIdx) ?? variations.first?.id
    }
}

#if DEBUG
/// Preview history tagged across two variations, so the pills show real
/// per-variation filtering (the shared `MockHistoryRepository` leaves the
/// variation nil, which the pills would filter away). Two sessions, so the
/// preview also shows the per-session date + alternating tint (BAK-310).
private struct VariationTaggedHistory: HistoryRepository {
    let first: Variation.ID
    let second: Variation.ID
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        [HistoricSetGroup(
            id: UUID(), date: Date.now.addingTimeInterval(-2 * 86_400),
            sets: [SessionSet(exerciseID: exerciseID, variationID: first, order: 0, reps: 10, weight: 55, type: .working),
                   SessionSet(exerciseID: exerciseID, variationID: first, order: 1, reps: 8, weight: 60, type: .working)]),
         HistoricSetGroup(
            id: UUID(), date: Date.now.addingTimeInterval(-5 * 86_400),
            sets: [SessionSet(exerciseID: exerciseID, variationID: second, order: 2, reps: 12, weight: 40, type: .working),
                   SessionSet(exerciseID: exerciseID, variationID: first, order: 3, reps: 9, weight: 57.5, type: .working)])]
    }
}

#Preview {
    let wide = Variation(name: "Wide", equipment: nil)
    let narrow = Variation(name: "Narrow", equipment: nil)
    let neutral = Variation(name: "Neutral", equipment: nil)
    let ex = Exercise(name: "Lat Pulldown", muscleGroup: "Back",
                      variations: [wide, narrow, neutral], defaultVariationID: wide.id)
    let workout = Workout(name: "Back", order: 0, exercises: [
        WorkoutExercise(exercise: ex, variationID: narrow.id, supersetGroup: nil,
                        sets: [SetSpec(reps: 10, rir: 2, type: .working),
                               SetSpec(reps: 8, rir: 1, type: .working)]),
    ])
    let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                               historyRepo: VariationTaggedHistory(first: narrow.id, second: wide.id),
                               sessionWriter: MockSessionWriter())
    m.startWorkout(workout); m.beginSets()
    return HistorySheet(model: m).environment(Theme())
}
#endif
