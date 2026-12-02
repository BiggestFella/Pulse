import SwiftUI

/// Swap during a live workout. Hosts the same full-catalog `ExercisePickerSheet`
/// the builders use, in `.replace` mode and pre-filtered to the current exercise's
/// muscle group. The current exercise is selectable so you can keep it but change
/// its variation; exercises with 2+ variations show an inline variation picker
/// seeded to the current/selected variation. "All" / search reach any exercise.
struct SwapSheet: View {
    let model: ActiveWorkoutModel
    var adding = false
    /// Attached at this view's body root, which is the top level of the sheet the
    /// flow presents — the only placement from which a sheet-on-a-sheet reliably
    /// presents (it silently fails from deeper in the content).
    @State private var editorIntent: ExerciseEditorIntent?
    @State private var makeUsual = false
    @State private var editingPair = false
    @State private var saving = false
    @State private var saveError: String?
    @Environment(Theme.self) private var theme

    private var exIdx: Int { model.currentStep.exIdx }

    private func apply(_ exercise: Exercise, variation: UUID?) {
        let index = exIdx
        let selection = ExerciseSelection(exercise: exercise, variationID: variation ?? exercise.defaultVariationID)
        guard makeUsual, let repository = model.positionRepository else {
            model.swap(exerciseIndex: index, to: exercise, variationID: selection.variationID)
            return
        }
        let workout = model.workout.id
        let slot = model.workout.exercises[index].id
        let started = model.startedAt
        saving = true
        saveError = nil
        Task {
            defer { saving = false }
            do {
                try await repository.makeUsual(selection, slot: slot, workout: workout)
                guard model.isActive, model.startedAt == started,
                      let currentIndex = model.workout.exercises.firstIndex(where: { $0.id == slot }) else { return }
                model.swap(exerciseIndex: currentIndex, to: exercise, variationID: selection.variationID)
            } catch { saveError = "Couldn’t change the saved workout. Retry or choose Today only." }
        }
    }

    var body: some View {
        let current = model.displayedExercise(forExercise: exIdx)
        let isMulti = ExercisePickerLogic.selectableVariations(current).count > 1
        // Seed the inline variation picker to the current/selected variation, or
        // the exercise's default — so a preselected multi-variation row never shows
        // a misleading "Default".
        let currentVar = model.displayedVariationID(forExercise: exIdx) ?? current.defaultVariationID
        VStack(spacing: theme.spacing[1]) {
            if !adding, model.currentSlotIsPlanned, model.positionRepository != nil {
                Picker("Swap applies to", selection: $makeUsual) {
                    Text("Today only").tag(false)
                    Text("Make this my usual").tag(true)
                }
                .pickerStyle(.segmented).padding(.horizontal, theme.spacing[3])
                if isMulti {
                    Button("Alternate positions for " + current.name) { editingPair = true }
                        .pulseStyle(.captionEmphasis).accessibilityIdentifier("swap.positions")
                }
                if let saveError { Text(saveError).pulseStyle(.caption).foregroundStyle(theme.ink) }
            }
            ExercisePickerSheet(
            catalog: model.catalog,
            loading: model.catalogLoading,
            errorText: model.catalogError,
            alreadyAdded: [],                       // current exercise is selectable (change its variation)
            initialMuscles: adding ? [] : [current.muscleGroup],
            mode: adding ? .add : .replace,
            preselectedVariations: (isMulti ? currentVar.map { [current.id: $0] } : nil) ?? [:],
            preselect: !adding && isMulti ? current.id : nil,
            // Only offered when a writable repository was injected.
            onCreate: model.editorRepository == nil ? nil : { prefillName, prefillMuscle in
                editorIntent = .create(
                    prefillName: prefillName.isEmpty ? nil : prefillName,
                    prefillMuscle: prefillMuscle.map { MuscleGroup.from(catalog: $0) })
            },
            onRetry: { Task { await model.loadCatalog() } },
            onCancel: { model.activeSheet = nil },
            onConfirm: { picked in
                if adding {
                    for pick in picked.reversed() {
                        if let ex = model.catalog.flatMap(\.exercises).first(where: { $0.id == pick.id }) {
                            model.addExercise(ex, variationID: pick.variationID)
                        }
                    }
                } else if let p = picked.first {
                    if let selected = model.catalog.flatMap(\.exercises).first(where: { $0.id == p.id }) {
                        apply(selected, variation: p.variationID)
                    }
                }
            })
        }
        .disabled(saving)
        .sheet(isPresented: $editingPair) {
            if let repo = model.positionRepository {
                PositionPairEditor(exercise: current, repository: repo) { model.positionRevision += 1 }
            }
        }
        .task { if model.catalog.isEmpty { await model.loadCatalog() } }
        .sheet(item: $editorIntent) { intent in
            if let repo = model.editorRepository {
                ExerciseEditorView(
                    model: ExerciseEditorModel(intent: intent, repo: repo,
                                               catalog: model.catalog.flatMap(\.exercises)),
                    // Swapped in by value rather than by catalog id: the loaded
                    // swap catalog comes from a read-only seam that may not be
                    // the same source the editor just wrote to, so resolving
                    // through `toCatalogID:` could find nothing. `swap` also
                    // closes this sheet (`activeSheet = nil`).
                    onSaved: { saved in
                        editorIntent = nil
                        if adding {
                            model.addExercise(saved, variationID: saved.defaultVariationID)
                        } else {
                            apply(saved, variation: saved.defaultVariationID)
                        }
                    },
                    onArchived: { editorIntent = nil },
                    onCancel: { editorIntent = nil })
                .environment(theme)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
    }
}
