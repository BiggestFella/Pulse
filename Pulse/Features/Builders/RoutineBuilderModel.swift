import Foundation
import Observation

@MainActor
@Observable
final class RoutineBuilderModel {
    var name: String = "New routine"
    var weeks: Int = 8
    var days: [BuilderDay]
    var pickerPresented = false
    var saveState: SaveState = .idle

    // Workout Picker state.
    var savedWorkouts: [Workout] = []
    var savedLoading = false
    var savedError: String? = nil

    private let routineRepo: any ProgramRepository
    private let workoutRepo: any WorkoutRepository

    /// `days` defaults to the prototype's sample split only on the `-uiMock`
    /// path (UI tests assert the seeded 4-workouts/wk split); a real user's
    /// builder opens empty so one accidental Save can't persist a program of
    /// fictional days (BAK-206). Previews pass the sample explicitly.
    init(routines: any ProgramRepository,
         workouts: any WorkoutRepository,
         days: [BuilderDay]? = nil) {
        self.routineRepo = routines
        self.workoutRepo = workouts
        self.days = days ?? (RepositoryContainer.useMock() ? BuilderSampleData.defaultRoutineDays : [])
    }

    var workoutsPerWeek: Int { days.filter { !$0.isRest }.count }

    func loadSavedWorkouts() async {
        savedLoading = true
        savedError = nil
        do {
            savedWorkouts = try await workoutRepo.fetchWorkouts()
        } catch {
            savedError = "Couldn't load workouts."
        }
        savedLoading = false
    }

    func incWeeks() { weeks += 1 }
    func decWeeks() { weeks = max(1, weeks - 1) }

    func addWorkout(_ day: BuilderDay) { days.append(day) }

    func addRestDay() {
        days.append(BuilderDay(name: "Rest", sub: "Recovery", isRest: true))
    }

    func removeDay(id: BuilderDay.ID) { days.removeAll { $0.id == id } }

    func save() async {
        saveState = .saving
        // Enumerate AFTER dropping rest days so persisted orders are contiguous
        // (0,1,2,… — not 0,1,2,4 across a rest day), and copy the picked library
        // workout's exercises so the routine keeps its content (BAK-206).
        let workouts = days
            .filter { !$0.isRest }
            .enumerated()
            .map { idx, day -> Workout in
                let source = day.sourceWorkoutID
                    .flatMap { id in savedWorkouts.first { $0.id == id } }
                return Workout(name: day.name, order: idx,
                               exercises: source.map(Self.clonedExercises(from:)) ?? [])
            }
        let draft = Program(name: name, weeks: weeks, workouts: workouts)
        do {
            _ = try await routineRepo.saveProgram(draft)
            saveState = .saved
        } catch {
            saveState = .error("Couldn't save routine.")
        }
    }

    /// Deep-copies a library workout's exercises with fresh `WorkoutExercise` /
    /// `SetSpec` ids — those ids are persisted primary keys, so reusing the
    /// source workout's rows under a second parent would collide on insert.
    private static func clonedExercises(from source: Workout) -> [WorkoutExercise] {
        source.exercises.map { we in
            var copy = we
            copy.id = UUID()
            copy.sets = we.sets.map { spec in
                var s = spec
                s.id = UUID()
                return s
            }
            return copy
        }
    }
}
