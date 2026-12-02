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
    @Environment(Theme.self) private var theme

    private var exIdx: Int { model.currentStep.exIdx }

    var body: some View {
        let current = model.displayedExercise(forExercise: exIdx)
        let isMulti = ExercisePickerLogic.selectableVariations(current).count > 1
        // Seed the inline variation picker to the current/selected variation, or
        // the exercise's default — so a preselected multi-variation row never shows
        // a misleading "Default".
        let currentVar = model.displayedVariationID(forExercise: exIdx) ?? current.defaultVariationID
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
                    model.swap(exerciseIndex: exIdx, toCatalogID: p.id, variationID: p.variationID)
                }
            })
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
                            model.swap(exerciseIndex: exIdx, to: saved, variationID: saved.defaultVariationID)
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
