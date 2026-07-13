import XCTest
@testable import Pulse

/// Covers the single-forward-pass PR derivation added for History's badges
/// (BAK-213) — it must agree with the per-session `count(in:allSessions:)`.
final class SessionPRsTests: XCTestCase {
    private let bench = UUID()
    private let squat = UUID()

    private func session(daysAgo: Int, sets: [(Exercise.ID, Int, Double, SetType)]) -> WorkoutSession {
        let start = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!
        return WorkoutSession(
            workoutID: UUID(), startedAt: start, endedAt: start.addingTimeInterval(3600),
            sets: sets.enumerated().map { i, s in
                SessionSet(exerciseID: s.0, order: i, reps: s.1, weight: s.2, type: s.3)
            })
    }

    func testForwardPassMatchesPerSessionDerivation() {
        let sessions = [
            session(daysAgo: 30, sets: [(bench, 8, 60, .working), (squat, 5, 100, .working)]),
            session(daysAgo: 20, sets: [(bench, 8, 65, .working)]),                 // bench PR
            session(daysAgo: 10, sets: [(bench, 8, 55, .working), (squat, 5, 90, .working)]), // no PR
            session(daysAgo: 5, sets: [(squat, 5, 120, .working)]),                 // squat PR
            session(daysAgo: 1, sets: [(bench, 8, 62, .warmup)]),                   // warmup never counts
        ]
        let forward = SessionPRs.sessionIDsWithPRs(in: sessions)
        for s in sessions {
            let expected = SessionPRs.count(in: s, allSessions: sessions) > 0
            XCTAssertEqual(forward.contains(s.id), expected,
                           "forward pass disagrees for session started \(s.startedAt)")
        }
        XCTAssertEqual(forward.count, 3) // both firsts + the two later PRs, minus the dud rows
    }

    func testForwardPassOrderIndependent() {
        let sessions = [
            session(daysAgo: 30, sets: [(bench, 8, 60, .working)]),
            session(daysAgo: 20, sets: [(bench, 8, 65, .working)]),
            session(daysAgo: 10, sets: [(bench, 8, 55, .working)]),
        ]
        let ascending = SessionPRs.sessionIDsWithPRs(in: sessions)
        let descending = SessionPRs.sessionIDsWithPRs(in: sessions.reversed())
        XCTAssertEqual(ascending, descending)
        XCTAssertEqual(ascending.count, 2) // first-ever + the 65kg improvement
    }

    func testEmptyAndSingleSession() {
        XCTAssertTrue(SessionPRs.sessionIDsWithPRs(in: []).isEmpty)
        let only = session(daysAgo: 1, sets: [(bench, 8, 60, .working)])
        XCTAssertEqual(SessionPRs.sessionIDsWithPRs(in: [only]), [only.id])
    }
}
