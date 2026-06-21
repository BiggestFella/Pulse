import XCTest
@testable import Pulse

@MainActor
final class ProgramDetailModelTests: XCTestCase {

    private func workout(_ name: String, weekdays: [Int], order: Int) -> Workout {
        Workout(name: name, weekdays: weekdays, order: order, exercises: [])
    }

    /// Two programs in an empty store: `ppl` (inactive, workouts out of weekday
    /// order) and `other` (currently the active one).
    private func seededRepo() async throws -> (InMemoryProgramRepository, ppl: Program, other: Program) {
        let repo = InMemoryProgramRepository(store: MockStore(seeded: false))
        let ppl = Program(name: "PPL", weeks: 6, isActive: false, workouts: [
            workout("Pull", weekdays: [3], order: 1),   // Wed
            workout("Push", weekdays: [1], order: 0),   // Mon
        ])
        let other = Program(name: "Other", weeks: 4, isActive: true, workouts: [])
        _ = try await repo.saveProgram(ppl)
        _ = try await repo.saveProgram(other)
        return (repo, ppl, other)
    }

    func testLoadOrdersWorkoutsByWeekdayAndReflectsActive() async throws {
        let (repo, ppl, _) = try await seededRepo()
        let model = ProgramDetailModel(programID: ppl.id, title: "PPL", programRepo: repo)
        await model.load()
        XCTAssertEqual(model.loadState, .loaded)
        XCTAssertEqual(model.workouts.map(\.name), ["Push", "Pull"])  // Mon before Wed
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(model.weeksLabel, "6-week program")
    }

    func testSetActiveMakesThisTheSingleActiveProgram() async throws {
        let (repo, ppl, other) = try await seededRepo()
        let model = ProgramDetailModel(programID: ppl.id, title: "PPL", programRepo: repo)
        await model.load()
        XCTAssertFalse(model.isActive)

        await model.setActive()

        XCTAssertTrue(model.isActive)
        let active = try await repo.activeProgram()
        XCTAssertEqual(active?.id, ppl.id, "this program is now active")
        let stillOther = try await repo.fetchProgram(id: other.id)
        XCTAssertEqual(stillOther?.isActive, false, "the previously-active program was deactivated")
    }

    func testSetActiveIsNoOpWhenAlreadyActive() async throws {
        let (repo, _, other) = try await seededRepo()
        let model = ProgramDetailModel(programID: other.id, title: "Other", programRepo: repo)
        await model.load()
        XCTAssertTrue(model.isActive)
        await model.setActive()           // already active → no-op, stays active
        XCTAssertTrue(model.isActive)
    }

    func testMissingProgramIsError() async {
        let repo = InMemoryProgramRepository(store: MockStore(seeded: false))
        let model = ProgramDetailModel(programID: UUID(), title: "Gone", programRepo: repo)
        await model.load()
        XCTAssertEqual(model.loadState, .error)
    }
}
