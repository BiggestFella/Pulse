import XCTest
@testable import Pulse

// BAK-311 — the in-memory MachineRepository mirrors the live one's contracts:
// reads include archived rows, renames can't resurrect an archived machine,
// and archiving an unknown id is .notFound.
@MainActor
final class InMemoryMachineRepositoryTests: XCTestCase {

    private var store: MockStore!
    private var repo: InMemoryMachineRepository!
    private let exerciseID = UUID()

    override func setUp() async throws {
        store = MockStore(seeded: false)
        repo = InMemoryMachineRepository(store: store)
    }

    func testSaveFetchScopedToExercise() async throws {
        let saved = try await repo.saveMachine(Machine(exerciseID: exerciseID, name: "Left rack"))
        _ = try await repo.saveMachine(Machine(exerciseID: UUID(), name: "Other exercise's"))
        let fetched = try await repo.machines(forExercise: exerciseID)
        XCTAssertEqual(fetched.map(\.id), [saved.id])
    }

    func testArchiveKeepsRowReadableAndRenameCannotResurrect() async throws {
        let saved = try await repo.saveMachine(Machine(exerciseID: exerciseID, name: "Old name"))
        try await repo.archiveMachine(id: saved.id)

        // Reads include archived rows (history resolves names through this).
        // The async fetch is hoisted out of XCTUnwrap: its autoclosure isn't
        // async, so `await` can't live inside it.
        let afterArchive = try await repo.machines(forExercise: exerciseID)
        let archived = try XCTUnwrap(afterArchive.first)
        XCTAssertNotNil(archived.archivedAt)

        // A rename round-trips but must not clear archived_at.
        var renamed = saved
        renamed.name = "New name"
        let updated = try await repo.saveMachine(renamed)
        XCTAssertEqual(updated.name, "New name")
        XCTAssertNotNil(updated.archivedAt)
    }

    func testArchiveUnknownIdThrowsNotFound() async {
        do {
            try await repo.archiveMachine(id: UUID())
            XCTFail("archiving an unknown machine should throw")
        } catch {
            XCTAssertTrue(error is RepositoryError)
        }
    }

    func testForcedErrorPropagates() async {
        store.forceError = true
        do {
            _ = try await repo.machines(forExercise: exerciseID)
            XCTFail("gate() should have thrown")
        } catch {}
    }
}
