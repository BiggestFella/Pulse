import XCTest
@testable import Pulse

final class RollingCycleTests: XCTestCase {
    let upper = Workout(name: "Upper A", order: 0, exercises: [])
    let lower = Workout(name: "Lower", weekdays: [1], order: 1, exercises: [])
    let cal = SampleData.calendar
    var first: Date { cal.date(from: DateComponents(year: 2026, month: 6, day: 1))! }
    func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: first)! }
    var cycle: RollingCycle {
        RollingCycle(workoutIDs: [upper.id, lower.id], restWeekdays: [7], startedAt: first)
    }
    func log(_ w: Workout, on n: Int, counts: Bool?) -> WorkoutSession {
        WorkoutSession(workoutID: w.id, startedAt: day(n), endedAt: day(n),
                       sets: [SessionSet(exerciseID: UUID(), order: 0, reps: 8, weight: 0, type: .working)],
                       countsTowardRotation: counts)
    }
    func resolved(_ n: Int, _ sessions: [WorkoutSession] = [], entry: DayPlan? = nil) -> DayPlan? {
        cycle.plan(on: day(n), today: day(n), entry: entry, workouts: [upper, lower], sessions: sessions, calendar: cal)
    }

    func testMissedDaysRepeatedPreviewAndPreferredRestDoNotConsumeUpper() {
        XCTAssertEqual(resolved(6), .rest)
        XCTAssertEqual(resolved(7), .workout(upper.id))
        XCTAssertEqual(resolved(7), .workout(upper.id))
        XCTAssertEqual(resolved(7, entry: .workout(lower.id)), .workout(lower.id))
        XCTAssertEqual(resolved(7, entry: .rest), .rest)
        XCTAssertEqual(resolved(8), .workout(upper.id))
    }

    func testSwitchPreservesDisplacedWorkoutAndConsumesLowerOnce() {
        let switched = log(lower, on: 7, counts: true)
        XCTAssertEqual(resolved(8, [switched]), .workout(upper.id))
        XCTAssertEqual(resolved(9, [switched, log(upper, on: 8, counts: true)]), .workout(upper.id))
        XCTAssertEqual(resolved(8, [log(upper, on: 7, counts: true)]), .workout(lower.id))
    }

    func testRepeatedWorkoutSlotsAndSwitchedRoundRestartInOriginalOrder() {
        let third = Workout(name: "Upper B", order: 2, exercises: [])
        let repeated = RollingCycle(workoutIDs: [upper.id, lower.id, third.id, lower.id],
                                    restWeekdays: [], startedAt: first)
        var history: [WorkoutSession] = []
        func next() -> UUID? {
            repeated.next(workouts: [upper, lower, third], sessions: history, through: day(8))
        }
        for (index, workout) in [lower, upper, third, lower].enumerated() {
            history.append(log(workout, on: index + 1, counts: true))
            XCTAssertEqual(next(), [upper.id, third.id, lower.id, upper.id][index])
        }
    }

    func testDatedOverrideAndPendingReplayUseOnlyOneSlot() {
        let session = log(upper, on: 1, counts: true)
        XCTAssertEqual(resolved(1, [session], entry: .workout(upper.id)), .done(session.id))
        XCTAssertEqual(resolved(1, [session], entry: .workout(lower.id)), .workout(lower.id))
        XCTAssertEqual(resolved(1, [session], entry: .rest), .rest)
        let repeated = RollingCycle(workoutIDs: [upper.id, upper.id, lower.id], restWeekdays: [], startedAt: first)
        XCTAssertEqual(repeated.next(workouts: [upper, lower], sessions: [session, session], through: day(8)), upper.id)
        XCTAssertEqual(repeated.next(workouts: [lower], sessions: [session], through: day(8)), lower.id)
    }

    func testShortenedChoiceHistoryBeforeCycleLegacyAndUnfinished() {
        XCTAssertEqual(resolved(8, [log(upper, on: 7, counts: false)]), .workout(upper.id))
        var incomplete = log(upper, on: 7, counts: true)
        incomplete.endedAt = nil
        XCTAssertEqual(resolved(8, [incomplete, log(upper, on: -1, counts: true), log(upper, on: 2, counts: nil)]), .workout(upper.id))
        XCTAssertEqual(resolved(8, [log(upper, on: 7, counts: true)]), .workout(lower.id))
    }
}

@MainActor
final class RotationOutcomeTests: XCTestCase {
    private let exercise = Exercise(name: "Curl", muscleGroup: "Arms", variations: [])

    private func start(_ writer: MockSessionWriter) -> ActiveWorkoutModel {
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                       historyRepo: MockHistoryRepository(), sessionWriter: writer)
        let row = WorkoutExercise(exercise: exercise, sets: [
            SetSpec(reps: 8, rir: 2, type: .working), SetSpec(reps: 8, rir: 2, type: .working)
        ])
        model.startWorkout(Workout(name: "Upper A", order: 0, exercises: [row]))
        model.beginSets()
        return model
    }

    func testShortenedDefaultsToHoldAndSaveRetryRetainsExplicitChoice() async {
        let writer = MockSessionWriter()
        for counts in [false, true] {
            let model = start(writer)
            model.logSet(reps: 8, weight: 5)
            model.afterRest()
            model.skipSet()
            XCTAssertEqual(model.phase, .summary)
            writer.failOnce = RepositoryError.forced
            await model.finishAndSave(countShortenedSession: counts)
            await model.retrySave()
            XCTAssertEqual(writer.saved.last?.countsTowardRotation, counts)
        }
    }

    func testEmptySessionCannotCountAndFullSessionDoesCount() async {
        let writer = MockSessionWriter()
        let empty = start(writer)
        empty.skipSet()
        empty.skipSet()
        await empty.finishAndSave(countShortenedSession: true)
        XCTAssertEqual(writer.saved.last?.countsTowardRotation, false)
        let full = start(writer)
        full.logSet(reps: 8, weight: 5)
        full.afterRest()
        full.logSet(reps: 8, weight: 5)
        await full.finishAndSave()
        XCTAssertEqual(writer.saved.last?.countsTowardRotation, true)
    }

    func testLegacyAndNewSessionReadBack() throws {
        let id = UUID(), workoutID = UUID()
        let legacy = #"{"id":"ID","workout_id":"WORKOUT","started_at":"2026-06-01T10:00:00Z"}"#
            .replacingOccurrences(of: "ID", with: id.uuidString)
            .replacingOccurrences(of: "WORKOUT", with: workoutID.uuidString)
        for choice in [nil, true, false] as [Bool?] {
            let payload = choice.map { legacy.dropLast() + ",\"counts_toward_rotation\":" + String($0) + "}" } ?? legacy
            let row = try SupabaseDecoding.decoder.decode(SessionReadRow.self, from: Data(payload.utf8))
            XCTAssertEqual(row.toModel().countsTowardRotation, choice)
            let data = try JSONEncoder().encode(row.toModel())
            XCTAssertEqual(try JSONDecoder().decode(WorkoutSession.self, from: data).countsTowardRotation, choice)
        }
    }
}
