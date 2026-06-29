import SwiftUI

/// Swap during a live workout. Hosts the same full-catalog `ExercisePickerSheet`
/// the builders use, in `.replace` mode and pre-filtered to the current exercise's
/// muscle group. The current exercise is selectable so you can keep it but change
/// its variation; exercises with 2+ variations show an inline variation picker
/// seeded to the current/selected variation. "All" / search reach any exercise.
struct SwapSheet: View {
    let model: ActiveWorkoutModel

    private var exIdx: Int { model.currentStep.exIdx }

    var body: some View {
        let current = model.displayedExercise(forExercise: exIdx)
        let isMulti = current.variations.count > 1
        // Seed the inline variation picker to the current/selected variation, or
        // the exercise's default — so a preselected multi-variation row never shows
        // a misleading "Default".
        let currentVar = model.displayedVariationID(forExercise: exIdx) ?? current.defaultVariationID
        ExercisePickerSheet(
            catalog: model.catalog,
            loading: model.catalogLoading,
            errorText: model.catalogError,
            alreadyAdded: [],                       // current exercise is selectable (change its variation)
            initialMuscles: [current.muscleGroup],
            mode: .replace,
            preselectedVariations: (isMulti ? currentVar.map { [current.id: $0] } : nil) ?? [:],
            preselect: isMulti ? current.id : nil,
            onRetry: { Task { await model.loadCatalog() } },
            onCancel: { model.activeSheet = nil },
            onConfirm: { picked in
                if let p = picked.first {
                    model.swap(exerciseIndex: exIdx, toCatalogID: p.id, variationID: p.variationID)
                }
            })
        .task { if model.catalog.isEmpty { await model.loadCatalog() } }
    }
}
