import XCTest
@testable import Pulse

final class BufferedWorkoutMergeTests: XCTestCase {
    func testRemoteParentWithoutChildrenKeepsLocallyCompletedSetsAndOutcome() {
        let logged = SessionSet(exerciseID: UUID(), order: 0, reps: 8, weight: 20, type: .working)
        let pending = WorkoutSession(workoutID: UUID(), startedAt: .distantPast, endedAt: .now,
                                     sets: [logged], countsTowardRotation: true)
        var parent = pending
        parent.sets = []
        parent.endedAt = nil
        parent.countsTowardRotation = nil
        let result = WorkoutSession.mergingBuffered([pending], into: [parent])
        XCTAssertEqual(result, [pending])
    }

    func testConfirmedCorrectionsAndNewerRemoteSetsWinOverBufferedReplay() {
        let original = SessionSet(exerciseID: UUID(), order: 0, reps: 8, weight: 20, type: .working)
        let unsynced = SessionSet(exerciseID: UUID(), order: 1, reps: 9, weight: 22, type: .working)
        let pending = WorkoutSession(workoutID: UUID(), startedAt: .distantPast, endedAt: .now,
                                     sets: [original, unsynced], countsTowardRotation: false)
        var corrected = original
        corrected.exerciseID = UUID()
        corrected.machineID = UUID()
        corrected.weight = 25
        let remoteOnly = SessionSet(exerciseID: UUID(), order: 2, reps: 6, weight: 16, type: .working)
        var remote = pending
        remote.sets = [corrected, remoteOnly]
        remote.countsTowardRotation = true
        let result = WorkoutSession.mergingBuffered([pending, pending], into: [remote])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.sets, [corrected, unsynced, remoteOnly])
        XCTAssertEqual(result.first?.countsTowardRotation, true)
    }
}
