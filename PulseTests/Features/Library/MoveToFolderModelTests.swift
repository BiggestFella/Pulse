import XCTest
@testable import Pulse

@MainActor
final class MoveToFolderModelTests: XCTestCase {
    func testSuccessfulMoveMarksSaved() async {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        let dest = try! await repo.createFolder(name: "Dest", color: .blue, parentID: nil)
        let workout = Workout(name: "Push", order: 0, exercises: [])
        store.programs = [Program(name: "P", weeks: 1, isActive: true, workouts: [workout])]

        let model = MoveToFolderModel(moving: .workout(workout.id), folders: repo)
        await model.load()
        await model.confirm(destination: dest.id)
        XCTAssertEqual(model.saveState, .saved)
        XCTAssertEqual(store.workoutFolderID[workout.id], dest.id)
    }

    /// BAK-228: a failed move must surface an error so the sheet does NOT
    /// dismiss as if it worked (the view only calls onDone on .saved).
    func testFailedMoveSurfacesErrorAndDoesNotMarkSaved() async {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        let dest = try! await repo.createFolder(name: "Dest", color: .blue, parentID: nil)
        let workout = Workout(name: "Push", order: 0, exercises: [])
        store.programs = [Program(name: "P", weeks: 1, isActive: true, workouts: [workout])]

        let model = MoveToFolderModel(moving: .workout(workout.id), folders: repo)
        await model.load()
        store.forceError = true
        await model.confirm(destination: dest.id)
        guard case .error = model.saveState else {
            return XCTFail("Expected saveState.error after a failed move, got \(model.saveState)")
        }
        XCTAssertNil(store.workoutFolderID[workout.id], "membership must be unchanged")
    }
}
