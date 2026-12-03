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
    @State private var createdExercises: [Exercise] = []
    @State private var presentedTarget: Target?
    @State private var editingPair = false
    @State private var saving = false
    @State private var saveError: String?
    @Environment(Theme.self) private var theme

    private var exIdx: Int { model.currentStep.exIdx }
    private var canUpdateWorkout: Bool { !adding && model.currentSlotIsPlanned && model.positionRepository != nil }

    private struct Target: Equatable {
        let startedAt: Date
        let slot: UUID
    }

    private var target: Target? {
        guard model.isActive, model.steps.indices.contains(model.stepIdx),
              model.workout.exercises.indices.contains(exIdx) else { return nil }
        return Target(startedAt: model.startedAt, slot: model.workout.exercises[exIdx].id)
    }

    private var catalog: [BuilderCatalogGroup] {
        guard !createdExercises.isEmpty else { return model.catalog }
        let added = Set(createdExercises.map(\.id))
        let exercises = model.catalog.flatMap(\.exercises).filter { !added.contains($0.id) }
        return WorkoutBuilderModel.group(exercises + createdExercises)
    }

    private func apply(_ pick: PickedExercise, updateWorkout: Bool = false) {
        guard let presentedTarget, presentedTarget == target,
              let exercise = catalog.lazy.flatMap(\.exercises).first(where: { $0.id == pick.id }) else { return }
        let index = exIdx
        let selection = ExerciseSelection(exercise: exercise, variationID: pick.variationID ?? exercise.defaultVariationID)
        if !updateWorkout {
            model.swap(exerciseIndex: index, to: exercise, variationID: selection.variationID)
            return
        }
        guard canUpdateWorkout, !saving, let repository = model.positionRepository else { return }
        let workout = model.workout.id
        saving = true
        saveError = nil
        Task {
            defer { saving = false }
            do {
                try await repository.makeUsual(selection, slot: presentedTarget.slot, workout: workout)
                guard target == presentedTarget else { return }
                model.swap(exerciseIndex: exIdx, to: exercise, variationID: selection.variationID)
            } catch { saveError = "Couldn’t update the saved workout. Try again or swap for today." }
        }
    }

    var body: some View {
        let current = model.displayedExercise(forExercise: exIdx)
        let isMulti = ExercisePickerLogic.selectableVariations(current).count > 1
        // Seed the inline variation picker to the current/selected variation, or
        // the exercise's default — so a preselected multi-variation row never shows
        // a misleading "Default".
        let currentVar = model.displayedVariationID(forExercise: exIdx) ?? current.defaultVariationID
        ExercisePickerSheet(
            catalog: catalog,
            loading: model.catalogLoading,
            errorText: model.catalogError,
            alreadyAdded: [],                       // current exercise is selectable (change its variation)
            initialMuscles: adding ? [] : [current.muscleGroup],
            mode: adding ? .add : .replace,
            preselectedVariations: (isMulti ? currentVar.map { [current.id: $0] } : nil) ?? [:],
            preselect: !adding && isMulti ? current.id : nil,
            createdReplacement: createdExercises.last,
            onEditPositions: canUpdateWorkout && isMulti ? { editingPair = true } : nil,
            onUpdateWorkout: canUpdateWorkout ? { apply($0, updateWorkout: true) } : nil,
            replaceError: saveError,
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
                    apply(p)
                }
            })
        .disabled(saving)
        .presentationBackground(theme.bg)
        .interactiveDismissDisabled(saving)
        .onAppear { if presentedTarget == nil { presentedTarget = target } }
        .onChange(of: target) { _, newTarget in
            if !adding && presentedTarget != newTarget { model.activeSheet = nil }
        }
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
                    onSaved: { saved in
                        editorIntent = nil
                        if adding {
                            model.addExercise(saved, variationID: saved.defaultVariationID)
                        } else {
                            createdExercises.append(saved)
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
