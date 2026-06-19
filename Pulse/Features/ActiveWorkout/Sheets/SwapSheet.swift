import SwiftUI

/// Swap during a live workout. Hosts the same full-catalog `ExercisePickerSheet`
/// the builders use, in `.replace` mode and pre-filtered to the current
/// exercise's muscle group — so related lifts show first, but "All" / search let
/// you swap for *any* exercise. The current exercise is dimmed (no swap-to-self).
struct SwapSheet: View {
    let model: ActiveWorkoutModel

    private var exIdx: Int { model.currentStep.exIdx }

    var body: some View {
        let current = model.displayedExercise(forExercise: exIdx)
        ExercisePickerSheet(
            catalog: model.catalog,
            loading: model.catalogLoading,
            errorText: model.catalogError,
            alreadyAdded: [current.id],
            initialMuscles: [current.muscleGroup],
            mode: .replace,
            onRetry: { Task { await model.loadCatalog() } },
            onCancel: { model.activeSheet = nil },
            onConfirm: { picked in
                if let id = picked.first?.id {
                    model.swap(exerciseIndex: exIdx, toCatalogID: id)
                }
            })
        .task { if model.catalog.isEmpty { await model.loadCatalog() } }
    }
}
