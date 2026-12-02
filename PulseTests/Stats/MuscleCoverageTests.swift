import XCTest
@testable import Pulse

final class MuscleCoverageTests: XCTestCase {
    let calendar = Calendar(identifier: .gregorian)
    let curl = Exercise(name: "Leg Curl", muscleGroup: "Legs", variations: [])
    let crunch = Exercise(name: "Crunch", muscleGroup: "Other", variations: [])
    let day8 = Date(timeIntervalSince1970: 1_798_800_000)

    func session(daysAgo: Int, _ exercise: Exercise, _ types: [SetType]) -> WorkoutSession {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: day8)!
        let sets = types.enumerated().map { i, type in
            SessionSet(exerciseID: exercise.id, order: i, reps: 8, weight: 30, type: type, machineID: UUID())
        }
        return WorkoutSession(workoutID: UUID(), startedAt: day, endedAt: day, sets: sets)
    }

    func testTrialControlShortfallAndRecencyCanGiveDifferentAnswers() {
        var preferences = CoverageSettings()
        preferences.targets = ["Hamstrings": 8, "Calves": 4, "Quads": 6]
        let history = [TrainingMuscle.hamstrings: MuscleCoverage(sets: 3, lastTrained: day8, daysSince: 1),
                       .calves: MuscleCoverage(sets: 2, lastTrained: day8, daysSince: 6),
                       .quads: MuscleCoverage(sets: 6, lastTrained: day8, daysSince: 9)]
        XCTAssertNil(CoverageCalculator.candidate(history, settings: preferences))
        preferences.mode = .shortfall
        XCTAssertEqual(CoverageCalculator.candidate(history, settings: preferences), .hamstrings)
        preferences.mode = .recency
        XCTAssertEqual(CoverageCalculator.candidate(history, settings: preferences), .calves)
        preferences.minimumDays = 10
        XCTAssertNil(CoverageCalculator.candidate(history, settings: preferences))
    }

    func testOptionsAdjustOnlyTheSessionCopyAndDiscardUnrelatedPrescribedWeight() {
        let row = Exercise(name: "Row", muscleGroup: "Back", variations: [])
        let hinge = Exercise(name: "Romanian Deadlift", muscleGroup: "Legs", variations: [])
        let set = SetSpec(reps: 10, rir: 2, type: .working, weight: 75)
        let upper = Workout(name: "Upper A", order: 0, exercises: [WorkoutExercise(exercise: row, sets: [set])])
        let lower = Workout(name: "Lower B", order: 1, exercises: [WorkoutExercise(exercise: curl, sets: [set])])
        let options = CoverageOption.options(for: .hamstrings, planned: upper, workouts: [upper,lower], exercises: [row,curl], settings: CoverageSettings())
        XCTAssertEqual(options.map(\.kind), [.switchWorkout, .substitute])
        XCTAssertEqual(options[0].workout, lower)
        XCTAssertEqual(options[1].workout.id, upper.id)
        XCTAssertNil(options[1].workout.exercises.first?.sets.first?.weight)
        XCTAssertEqual(upper.exercises.first?.exercise.id, row.id)
        let more = CoverageOption.options(for: .hamstrings, planned: lower, workouts: [upper,lower], exercises: [hinge], settings: CoverageSettings())
        XCTAssertEqual(more.first?.kind, .addSet)
        XCTAssertEqual(more.first?.workout.exercises.first?.sets.count, 2)
        XCTAssertEqual(lower.exercises[0].sets.count, 1)
    }

    func testLongBreakAndUnknownHistoryRemainDistinct() {
        var settings = CoverageSettings()
        settings.mode = .recency
        settings.targets = ["Hamstrings": 8, "Calves": 8]
        let totals = CoverageCalculator.summarize(sessions: [session(daysAgo: 40, curl, [.amrap])],
            exercises: [curl], settings: settings, asOf: day8, calendar: calendar)
        XCTAssertEqual(totals[.hamstrings]?.sets, 0)
        XCTAssertEqual(totals[.hamstrings]?.daysSince, 40)
        XCTAssertNil(totals[.calves]?.lastTrained)
        XCTAssertEqual(CoverageCalculator.candidate(totals, settings: settings), .hamstrings)
        settings.attributions[curl.id.uuidString] = TrainingMuscle.calves.rawValue
        let reassigned = CoverageCalculator.summarize(sessions: [session(daysAgo: 1, curl, [.working])],
            exercises: [curl], settings: settings, asOf: day8, calendar: calendar)
        XCTAssertEqual(reassigned[.calves]?.sets, 1)
        XCTAssertNil(reassigned[.hamstrings])
    }

    func testThreeCurlSessionsAndMissedDaysUseActualWorkingSetsAndDates() {
        var first = session(daysAgo: 7, curl, [.working,.working,.working,.warmup])
        first.startedAt = calendar.startOfDay(for: first.startedAt)
        first.endedAt = first.startedAt.addingTimeInterval(600)
        let mid = session(daysAgo: 4, curl, [.working,.working,.working])
        let last = session(daysAgo: 1, curl, [.working,.working,.failure,.dropset])
        let olderCrunch = session(daysAgo: 13, crunch, [.working])
        let all = [first, mid, last, last, olderCrunch, session(daysAgo: 1, crunch, [])]
        func coverage(_ sessions: [WorkoutSession]) -> [TrainingMuscle: MuscleCoverage] {
            CoverageCalculator.summarize(sessions: sessions, exercises: [curl, crunch], settings: CoverageSettings(),
                                         asOf: day8, calendar: calendar)
        }
        XCTAssertEqual(coverage(all)[.hamstrings]?.sets, 9)
        XCTAssertEqual(coverage(all)[.hamstrings]?.daysSince, 1)
        XCTAssertEqual(coverage(all)[.abs]?.daysSince, 13)
        XCTAssertEqual(coverage([first, olderCrunch])[.hamstrings]?.sets, 3)
        XCTAssertEqual(coverage([first, olderCrunch])[.hamstrings]?.daysSince, 7)
        var corrected = mid
        corrected.sets[0].exerciseID = crunch.id
        XCTAssertEqual(coverage([first, corrected, last])[.hamstrings]?.sets, 8)
    }
}
