import Foundation
import Observation

/// Drives the Program Detail screen (BAK-43): a program's workouts in weekly-split
/// order plus a "set as active" action. Mirrors `WorkoutDetailModel`. Loads the
/// fully-hydrated program via `ProgramRepository.fetchProgram(id:)`.
@MainActor
@Observable
final class ProgramDetailModel {
    let programID: Program.ID
    let title: String
    private(set) var loadState: LibraryLoadState = .loading
    private(set) var program: Program?
    private(set) var workouts: [Workout] = []   // ordered by earliest scheduled weekday
    private(set) var isActive = false

    private let programRepo: any ProgramRepository
    private let onOpenWorkout: (Workout) -> Void

    init(programID: Program.ID, title: String,
         programRepo: any ProgramRepository,
         onOpenWorkout: @escaping (Workout) -> Void = { _ in }) {
        self.programID = programID
        self.title = title
        self.programRepo = programRepo
        self.onOpenWorkout = onOpenWorkout
    }

    /// e.g. "6-week program".
    var weeksLabel: String { "\(program?.weeks ?? 0)-week program" }

    func load() async {
        loadState = .loading
        do {
            guard let p = try await programRepo.fetchProgram(id: programID) else {
                reset(); loadState = .error; return
            }
            program = p
            isActive = p.isActive
            workouts = Self.orderedByWeekday(p.workouts)
            loadState = .loaded
        } catch {
            reset(); loadState = .error
        }
    }

    func open(_ workout: Workout) { onOpenWorkout(workout) }

    /// Make this the single active program. No-op when already active or not loaded.
    /// Non-destructive, so a failure is left quiet — the badge just doesn't flip.
    func setActive() async {
        guard let p = program, !isActive else { return }
        do {
            try await programRepo.setActiveProgram(id: p.id)
            isActive = true
            program?.isActive = true
        } catch {
            // leave state as-is
        }
    }

    private func reset() { program = nil; workouts = []; isActive = false }

    /// Weekly-split order: earliest scheduled weekday first (1=Mon…7=Sun),
    /// unscheduled last, `order` as the stable tiebreak.
    static func orderedByWeekday(_ workouts: [Workout]) -> [Workout] {
        workouts.sorted { a, b in
            let ka = a.weekdays.min() ?? Int.max
            let kb = b.weekdays.min() ?? Int.max
            return ka != kb ? ka < kb : a.order < b.order
        }
    }
}
