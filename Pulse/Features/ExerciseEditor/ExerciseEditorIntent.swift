import Foundation

/// Why the editor is open. Drives its title, which fields are shown, and what
/// `save()` writes.
enum ExerciseEditorIntent: Equatable {
    /// Brand-new exercise. Prefills come from wherever the user was: the
    /// picker's search text and active muscle filter.
    case create(prefillName: String?, prefillMuscle: MuscleGroup?)
    /// Rename / re-group / re-note an existing custom exercise.
    case edit(Exercise)
    /// Attach a variation to any exercise, curated included. Name and muscle
    /// group are read-only.
    case addVariation(to: Exercise)

    var isCreate: Bool { if case .create = self { return true }; return false }

    /// The view keys read-only name/muscle fields off this, and the model keys
    /// "never write the exercise row" off it — one definition for both.
    var isAddVariation: Bool { if case .addVariation = self { return true }; return false }

    var title: String {
        switch self {
        case .create:       return "New exercise"
        case .edit:         return "Edit exercise"
        case .addVariation: return "Add variation"
        }
    }

    var eyebrow: String {
        switch self {
        case .create:       return "CREATE EXERCISE"
        case .edit:         return "EDIT EXERCISE"
        case .addVariation: return "ADD VARIATION"
        }
    }
}

/// Lets hosts drive the editor with `.sheet(item:)`. Stable enough for
/// presentation: the id changes only when the user opens a *different* editor,
/// so re-rendering the host never rebuilds the open sheet.
extension ExerciseEditorIntent: Identifiable {
    var id: String {
        switch self {
        case let .create(name, muscle):   return "create-\(name ?? "")-\(muscle?.rawValue ?? "")"
        case let .edit(exercise):         return "edit-\(exercise.id.uuidString)"
        case let .addVariation(exercise): return "addvar-\(exercise.id.uuidString)"
        }
    }
}
