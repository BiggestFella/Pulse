import Foundation
import Observation

@MainActor
@Observable
final class WorkoutBuilderModel {
    var name: String = ""
    var targets: Set<MuscleGroup> = []
    var items: [BuilderExercise] = []
    var pickerPresented = false
    var isReordering = false
    var editingItemID: BuilderExercise.ID? = nil
    var saveState: SaveState = .idle
    /// The builder row currently being replaced (drives a single-select picker).
    var replacingItemID: BuilderExercise.ID? = nil
    var loadState: LibraryLoadState = .loading

    // Exercise Picker state.
    var catalog: [BuilderCatalogGroup] = []
    var catalogLoading = false
    var catalogError: String? = nil

    let workoutID: Workout.ID
    /// Preserved verbatim across an in-place save (these are edited elsewhere — the
    /// recurring weekdays on WorkoutDetail, the order by the library). The editor
    /// only changes name / targets / exercises.
    private var weekdays: [Int] = []
    private var order: Int = 0
    private var restSeconds: Int? = nil   // preserved across save (edited in the Settings sheet)
    private var notes: String = ""        // preserved across save (edited in the Settings sheet)
    private let catalogRepo: any ExerciseRepository
    private let workoutRepo: any WorkoutRepository

    init(workoutID: Workout.ID, catalog: any ExerciseRepository, workouts: any WorkoutRepository) {
        self.workoutID = workoutID
        self.catalogRepo = catalog
        self.workoutRepo = workouts
    }

    /// The catalog repository, so the view can build an `ExerciseEditorModel`
    /// without a second injection path down to the picker sheet.
    var editorRepository: any ExerciseRepository { catalogRepo }

    /// Hydrates the editor from the persisted workout. The wizard creates an empty
    /// workout first, so on first open this loads the wizard's name/targets and an
    /// empty exercise list; for edit it loads the full graph.
    func load() async {
        loadState = .loading
        guard let w = try? await workoutRepo.fetchWorkout(id: workoutID) else {
            loadState = .error; return
        }
        name = w.name
        targets = Set(w.targets)
        weekdays = w.weekdays
        order = w.order
        restSeconds = w.restSeconds
        notes = w.notes
        items = w.exercises.map {
            BuilderExercise(exercise: $0.exercise, variationID: $0.variationID,
                            supersetGroup: $0.supersetGroup, tempo: $0.tempo, sets: $0.sets)
        }
        loadState = .loaded
    }

    var totalSets: Int { items.reduce(0) { $0 + $1.sets.count } }

    /// The set of exercise ids already in the builder (drives picker dimming).
    var addedExerciseIDs: Set<Exercise.ID> { Set(items.map { $0.exercise.id }) }

    func loadCatalog() async {
        catalogLoading = true
        catalogError = nil
        do {
            catalog = Self.group(try await catalogRepo.fetchCatalog())
        } catch {
            catalogError = "Couldn't load exercises."
        }
        catalogLoading = false
    }

    /// Group a flat catalog by muscle, preserving first-appearance order.
    static func group(_ exercises: [Exercise]) -> [BuilderCatalogGroup] {
        var order: [String] = []
        var byMuscle: [String: [Exercise]] = [:]
        for ex in exercises {
            if !order.contains(ex.muscleGroup) { order.append(ex.muscleGroup) }
            byMuscle[ex.muscleGroup, default: []].append(ex)
        }
        return order.map { BuilderCatalogGroup(muscle: $0, exercises: byMuscle[$0] ?? []) }
    }

    /// Append picked exercises (deduped against existing + within the batch), each
    /// seeded with its chosen variation (fallback: the exercise default) and one
    /// working set. Picks are resolved against the loaded catalog; an unresolvable
    /// id is skipped (the row came from that catalog).
    func addExercises(_ picked: [PickedExercise]) {
        let lookup = catalogByID
        for p in picked {
            guard let exercise = lookup[p.id] else { continue }
            addExercise(exercise, variationID: p.variationID)
        }
    }

    /// Append an exercise the caller already holds, bypassing the loaded catalog.
    /// The seeding path for `addExercises` too, so both stay identical.
    ///
    /// Needed by value because `loadCatalog()` swallows a failure into
    /// `catalogError` and leaves `catalog` untouched: an exercise just created in
    /// the editor would then fail to resolve through `catalogByID` and be dropped
    /// silently — a save that visibly did nothing, with the error stranded on a
    /// picker that has already dismissed. Mirrors
    /// `ActiveWorkoutModel.swap(exerciseIndex:to:)`, which exists for the same
    /// reason.
    func addExercise(_ exercise: Exercise, variationID: Variation.ID? = nil) {
        guard !addedExerciseIDs.contains(exercise.id) else { return }
        items.append(BuilderExercise(
            exercise: exercise,
            variationID: variationID ?? exercise.defaultVariationID,
            supersetGroup: nil,
            sets: [SetSpec(reps: 10, rir: 2, type: .working)]))
    }

    /// All catalog exercises by id (loaded catalog), for resolving picks.
    private var catalogByID: [Exercise.ID: Exercise] {
        Dictionary(uniqueKeysWithValues: catalog.flatMap { $0.exercises }.map { ($0.id, $0) })
    }

    /// Swap the exercise at `itemID` for `picked`, keeping its sets and superset
    /// grouping. Variation resets to the picked variation (or the new exercise's
    /// default).
    func replaceExercise(itemID: BuilderExercise.ID, with picked: PickedExercise) {
        guard let exercise = catalogByID[picked.id] else { return }
        replaceExercise(itemID: itemID, with: exercise, variationID: picked.variationID)
    }

    /// Replace by value, for an exercise the caller already holds — see
    /// `addExercise(_:variationID:)` for why the catalog can't be trusted here.
    func replaceExercise(itemID: BuilderExercise.ID, with exercise: Exercise,
                         variationID: Variation.ID? = nil) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].exercise = exercise
        items[i].variationID = variationID ?? exercise.defaultVariationID
        // sets, supersetGroup and tempo intentionally untouched
    }

    func removeItem(id: BuilderExercise.ID) {
        items.removeAll { $0.id == id }
    }

    /// Reorder exercises (drag-to-move from the builder's edit mode). Operates on
    /// the flat `items` array; moving a row out of a contiguous superset run
    /// naturally breaks that run, which matches the user's intent.
    func move(from source: IndexSet, to destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
    }

    /// Reorder by final position: the row at `from` ends up at index `to`.
    /// `move(from:to:)` above takes SwiftUI's *pre-removal* insertion offset,
    /// which is one higher than the landing index when moving down — the reorder
    /// list thinks in landing indices, so the translation lives here rather than
    /// in the view.
    func moveItem(from: Int, to: Int) {
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return }
        items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }

    /// Toggle the link between row `idx` and `idx+1`. No-op on the last row.
    func toggleLink(at idx: Int) {
        guard idx >= 0, idx + 1 < items.count else { return }
        let a = items[idx].supersetGroup
        let b = items[idx + 1].supersetGroup
        if let a, a == b {
            items[idx + 1].supersetGroup = nil       // break the lower row out
        } else {
            let group = a ?? UUID().uuidString
            items[idx].supersetGroup = group
            items[idx + 1].supersetGroup = group
        }
    }

    func addSet(itemID: BuilderExercise.ID) {
        guard let i = items.firstIndex(where: { $0.id == itemID }),
              let last = items[i].sets.last else { return }
        items[i].sets.append(SetSpec(reps: last.reps, rir: last.rir, type: .working,
                                     weight: last.weight))
    }

    func removeSet(itemID: BuilderExercise.ID, index: Int) {
        guard let i = items.firstIndex(where: { $0.id == itemID }),
              items[i].sets.count > 1,
              items[i].sets.indices.contains(index) else { return }
        items[i].sets.remove(at: index)
    }

    func updateSet(itemID: BuilderExercise.ID, index: Int, reps: Int, rir: Int, type: SetType) {
        guard let i = items.firstIndex(where: { $0.id == itemID }),
              items[i].sets.indices.contains(index) else { return }
        items[i].sets[index].reps = max(0, reps)
        items[i].sets[index].rir = min(5, max(0, rir))
        items[i].sets[index].type = type
    }

    /// Set or clear this set's planned weight target, in canonical kg (the
    /// editor converts lb entry at the input boundary — BAK-239). An empty or
    /// zero entry clears the target: `nil` is stored, never 0 (BAK-235).
    func updateSetWeight(itemID: BuilderExercise.ID, index: Int, weight: Double?) {
        guard let i = items.firstIndex(where: { $0.id == itemID }),
              items[i].sets.indices.contains(index) else { return }
        items[i].sets[index].weight = weight.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Switch which variation of the exercise this item uses (e.g. barbell vs
    /// dumbbell). The picked id must belong to the exercise's `variations`.
    func updateVariation(itemID: BuilderExercise.ID, variationID: Variation.ID?) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].variationID = variationID
    }

    /// Set or clear this exercise's per-exercise tempo prescription. `nil` clears it.
    func updateTempo(itemID: BuilderExercise.ID, tempo: Tempo?) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].tempo = tempo
    }

    /// Toggle a muscle Target on/off.
    func toggleTarget(_ m: MuscleGroup) {
        if targets.contains(m) { targets.remove(m) } else { targets.insert(m) }
    }

    /// The draft persisted by `save()` — rebuilds the SAME workout (id, weekdays,
    /// order preserved) so an in-place save never changes identity or scheduling.
    /// Targets are emitted in canonical `MuscleGroup.allCases` order.
    func makeDraft() -> Workout {
        let workoutExercises = items.map {
            WorkoutExercise(exercise: $0.exercise, variationID: $0.variationID,
                            supersetGroup: $0.supersetGroup, tempo: $0.tempo, sets: $0.sets)
        }
        return Workout(id: workoutID, name: name, weekdays: weekdays, order: order,
                       exercises: workoutExercises,
                       targets: MuscleGroup.allCases.filter { targets.contains($0) },
                       restSeconds: restSeconds, notes: notes)
    }

    func save() async {
        saveState = .saving
        do {
            _ = try await workoutRepo.saveWorkout(makeDraft())
            saveState = .saved
        } catch {
            // Surface the underlying reason (no program to attach to, auth/network,
            // a foreign-key violation, …) instead of an opaque failure.
            saveState = .error("Couldn't save workout — \(error.localizedDescription)")
        }
    }
}
