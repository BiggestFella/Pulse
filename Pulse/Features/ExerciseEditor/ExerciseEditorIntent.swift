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
