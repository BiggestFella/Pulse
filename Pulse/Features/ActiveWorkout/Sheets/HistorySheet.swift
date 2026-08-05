import SwiftUI

/// Recent history for the current exercise while a workout is running. When the
/// exercise has 2+ variations, a pill row across the top switches which
/// variation's history you're viewing — seeded to the variation selected for the
/// workout, so the sheet opens on "how did this variation go last time".
struct HistorySheet: View {
    let model: ActiveWorkoutModel
    @Environment(Theme.self) private var theme
    /// All recent sets for the exercise, across variations — fetched once, then
    /// re-filtered per pill in-memory (no repository round-trip on each tap).
    @State private var allSets: [SessionSet] = []
    @State private var loaded = false
    /// nil until seeded to the workout-selected variation (`seedSelection`).
    /// Pills only show with 2+ variations, where every real selection is a
    /// non-nil id, so nil unambiguously means "not yet seeded".
    @State private var selectedVariationID: Variation.ID?

    private var exIdx: Int { model.currentStep.exIdx }
    private var variations: [Variation] { model.historyVariations(forExercise: exIdx) }
    private var showsPills: Bool { !variations.isEmpty }
    private var visibleSets: [SessionSet] {
        showsPills ? model.historySets(allSets, forVariation: selectedVariationID) : allSets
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
            if loaded && visibleSets.isEmpty {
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
        .task {
            allSets = await model.history(for: exIdx)
            loaded = true
        }
    }

    private var variationPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacing[1]) {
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
                ForEach(Array(visibleSets.enumerated()), id: \.offset) { idx, s in
                    HStack {
                        Text("\(s.reps) reps").foregroundStyle(theme.ink)
                        Spacer()
                        Text(WeightFormat.weight(s.weight, unit: model.units))
                            .pulseStyle(.monoBody)
                            .foregroundStyle(theme.inkSoft)
                    }
                    .padding(theme.spacing[2])
                    .frame(maxWidth: .infinity)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
                    // One element per row: VoiceOver reads "10 reps, 55 kg" as a
                    // unit, and the scrolling test can address a row by position.
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("history.set.\(idx)")
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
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
/// variation nil, which the pills would filter away).
private struct VariationTaggedHistory: HistoryRepository {
    let first: Variation.ID
    let second: Variation.ID
    func recentSets(exerciseID: Exercise.ID) async throws -> [SessionSet] {
        [SessionSet(exerciseID: exerciseID, variationID: first, order: 0, reps: 10, weight: 55, type: .working),
         SessionSet(exerciseID: exerciseID, variationID: first, order: 1, reps: 8, weight: 60, type: .working),
         SessionSet(exerciseID: exerciseID, variationID: second, order: 2, reps: 12, weight: 40, type: .working)]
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
