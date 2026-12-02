import XCTest
@testable import Pulse

@MainActor
final class SessionEditingTests: XCTestCase {
    func testJumpLogsActualPositionIndependentlyOfPlannedPosition() throws {
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                       historyRepo: MockHistoryRepository(),
                                       sessionWriter: MockSessionWriter())
        model.startWorkout(ActiveWorkoutSample.workout)
        model.beginSets()
        model.jump(toExerciseIndex: 1)
        let planned = model.stepIdx
        model.logSet(reps: 9, weight: 25)
        XCTAssertGreaterThan(planned, 0)
        XCTAssertEqual(try XCTUnwrap(model.loggedSets[planned]).order, 0)
    }
}
