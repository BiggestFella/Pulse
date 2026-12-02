import SwiftUI

/// Advice stays optional. Merely showing this view never writes a set or changes a workout.
struct PositionSuggestionView: View {
    let exercise: Exercise
    let planned: UUID?
    let repository: any PositionRepository
    let onUse: (UUID) -> Void
    @State private var suggestion: PositionAdvice?
    @Environment(Theme.self) private var theme



    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[0]) {
            if let suggestion {
                VStack(alignment: .leading, spacing: theme.spacing[1]) {
                    Text("You did \(suggestion.previous.name) on \(suggestion.last.workoutName ?? "your last workout"), \(suggestion.last.trainedAt.formatted(date: .abbreviated, time: .omitted)).")
                        .pulseStyle(.caption).foregroundStyle(theme.inkSoft)
                    if suggestion.next.id != planned {
                        Button("Use \(suggestion.next.name) today") { onUse(suggestion.next.id) }
                            .pulseStyle(.captionEmphasis).accessibilityIdentifier("rotation.use")
                    } else {
                        Text("\(suggestion.next.name) is planned today.").pulseStyle(.captionEmphasis)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task {
            do {
                let result = try await PositionAdvice.forSlot(exercise: exercise, planned: planned, repository: repository)
                if !Task.isCancelled { suggestion = result }
            } catch { /* Optional advice must never interrupt logging. */ }
        }
    }
}

struct PositionPairEditor: View {
    let exercise: Exercise
    let repository: any PositionRepository
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Theme.self) private var theme
    @State private var first: UUID?
    @State private var second: UUID?
    @State private var enabled = false
    @State private var loading = true
    @State private var ready = false
    @State private var problem: String?
    private var variations: [Variation] { exercise.variations.filter { $0.archivedAt == nil } }

    var body: some View {
        NavigationStack {
            Form {
                Toggle("Alternate two positions", isOn: $enabled)
                if enabled {
                    picker("First position", $first)
                    picker("Second position", $second)
                    Text("Only completed working sets for these two positions guide the next suggestion.")
                        .pulseStyle(.caption).foregroundStyle(theme.inkSoft)
                }
                if let problem {
                    Text(problem)
                    if !ready { Button("Retry") { Task { await load() } } }
                }
            }
            .navigationTitle(exercise.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(loading || !ready || (enabled && (first == nil || second == nil || first == second)))
                }
            }
            .task { await load() }
        }
    }

    private func picker(_ title: String, _ selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text("Choose").tag(UUID?.none)
            ForEach(variations) { variation in Text(variation.name).tag(Optional(variation.id)) }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let pair = try await repository.pair(for: exercise.id)
            first = pair?.first ?? variations.first?.id
            second = pair?.second ?? variations.dropFirst().first?.id
            enabled = pair != nil
            ready = true
            problem = nil
        } catch { problem = "Couldn’t load your position settings." }
    }

    private func save() async {
        loading = true
        defer { loading = false }
        do {
            let pair: PositionPair?
            if enabled {
                guard let first, let second, first != second else { return }
                pair = PositionPair(first: first, second: second)
            } else {
                pair = nil
            }
            try await repository.save(pair: pair, for: exercise.id)
            onSaved()
            dismiss()
        } catch { problem = "Couldn’t save these positions. Try again." }
    }
}

struct WorkoutPositionGuidance: View {
    let model: ActiveWorkoutModel
    let index: Int

    var body: some View {
        let exercise = model.displayedExercise(forExercise: index)
        if let repo = model.positionRepository, model.swaps[index] == nil, exercise.variations.count > 1,
           !model.loggedSets.keys.contains(where: { model.steps.indices.contains($0) && model.steps[$0].exIdx == index }) {
            PositionSuggestionView(exercise: exercise, planned: model.displayedVariationID(forExercise: index) ?? exercise.defaultVariationID,
                                   repository: repo) { id in
                model.swap(exerciseIndex: index, to: exercise, variationID: id)
            }
            .id("\(model.workout.exercises[index].id)-\(exercise.id)-\(model.positionRevision)")
        }
    }
}

#Preview {
    let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(), historyRepo: MockHistoryRepository(),
                                   sessionWriter: MockSessionWriter())
    let exercise = ActiveWorkoutSample.bench
    return PositionPairEditor(exercise: exercise, repository: InMemoryPositionRepository(store: MockStore())) {
        model.positionRevision += 1
    }.environment(Theme())
}
