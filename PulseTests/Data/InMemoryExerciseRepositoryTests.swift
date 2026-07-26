import XCTest
@testable import Pulse

@MainActor
final class InMemoryExerciseRepositoryTests: XCTestCase {
    private var store: MockStore!
    private var repo: InMemoryExerciseRepository!

    override func setUp() async throws {
        store = MockStore()
        repo = InMemoryExerciseRepository(store: store)
    }

    private func makeCustom(_ name: String, muscle: String = "Chest") async throws -> Exercise {
        try await repo.saveExercise(
            Exercise(name: name, muscleGroup: muscle, variations: [], isCustom: true))
    }

    func testSaveExerciseInsertsThenUpdates() async throws {
        let created = try await makeCustom("Hammer Row", muscle: "Back")
        let catalogAfterCreate = try await repo.fetchCatalog()
        XCTAssertTrue(catalogAfterCreate.contains { $0.id == created.id })

        var renamed = created
        renamed.name = "Hammer Row (Wide)"
        _ = try await repo.saveExercise(renamed)
        let fetched = try await repo.fetchExercise(id: created.id)
        XCTAssertEqual(fetched?.name, "Hammer Row (Wide)")
        let catalogAfterRename = try await repo.fetchCatalog()
        XCTAssertEqual(catalogAfterRename.filter { $0.id == created.id }.count, 1)
    }

    func testArchivedExerciseLeavesPickListsButStaysFetchableByID() async throws {
        let created = try await makeCustom("Belt Squat", muscle: "Legs")
        try await repo.archiveExercise(id: created.id)

        let catalog = try await repo.fetchCatalog()
        XCTAssertFalse(catalog.contains { $0.id == created.id })
        let legsList = try await repo.fetchExercises(muscleGroup: "Legs")
        XCTAssertFalse(legsList.contains { $0.id == created.id })
        let anyLegs = try await repo.fetchCatalog().first { $0.muscleGroup == "Legs" }!
        let alternatives = try await repo.alternatives(for: anyLegs.id)
        XCTAssertFalse(alternatives.contains { $0.id == created.id })

        // Still resolvable so history and existing workouts render.
        let fetched = try await repo.fetchExercise(id: created.id)
        XCTAssertEqual(fetched?.id, created.id)
        XCTAssertNotNil(fetched?.archivedAt)
    }

    func testSaveVariationAttachesToACuratedExercise() async throws {
        let curated = try await repo.fetchCatalog().first { !$0.isCustom }!
        let before = curated.variations.count
        let v = try await repo.saveVariation(
            Variation(name: "Smith", equipment: "Smith machine", isCustom: true),
            exerciseID: curated.id)

        let after = try await repo.fetchExercise(id: curated.id)!
        XCTAssertEqual(after.variations.count, before + 1)
        XCTAssertTrue(after.variations.contains { $0.id == v.id && $0.isCustom })
        // The curated exercise itself is untouched.
        XCTAssertFalse(after.isCustom)
        XCTAssertEqual(after.defaultVariationID, curated.defaultVariationID)
    }

    func testArchivedVariationStaysInTheEmbedForHistory() async throws {
        let curated = try await repo.fetchCatalog().first { !$0.isCustom }!
        let v = try await repo.saveVariation(
            Variation(name: "Temporary", isCustom: true), exerciseID: curated.id)
        try await repo.archiveVariation(id: v.id)

        let after = try await repo.fetchExercise(id: curated.id)!
        let stored = after.variations.first { $0.id == v.id }
        XCTAssertNotNil(stored, "archived variations must survive so logged sets render their name")
        XCTAssertNotNil(stored?.archivedAt)
    }

    func testSaveNotesUpsertsAndTrimmedEmptyClears() async throws {
        let curated = try await repo.fetchCatalog().first { !$0.isCustom }!
        try await repo.saveNotes("seat pin 4", for: curated.id)
        let afterFirst = try await repo.fetchExercise(id: curated.id)
        XCTAssertEqual(afterFirst?.notes, "seat pin 4")

        try await repo.saveNotes("pronated grip", for: curated.id)
        let afterSecond = try await repo.fetchExercise(id: curated.id)
        XCTAssertEqual(afterSecond?.notes, "pronated grip")

        try await repo.saveNotes("   ", for: curated.id)
        let afterThird = try await repo.fetchExercise(id: curated.id)
        XCTAssertNil(afterThird?.notes)
    }

    func testForcedErrorModeAppliesToWrites() async throws {
        store.forceError = true
        do {
            _ = try await repo.saveExercise(
                Exercise(name: "X", muscleGroup: "Chest", variations: [], isCustom: true))
            XCTFail("expected RepositoryError.forced")
        } catch {
            XCTAssertEqual(error as? RepositoryError, .forced)
        }
    }

    func testArchiveExerciseThrowsNotFoundForUnknownID() async throws {
        do {
            try await repo.archiveExercise(id: UUID())
            XCTFail("expected RepositoryError.notFound")
        } catch {
            XCTAssertEqual(error as? RepositoryError, .notFound)
        }
    }

    func testArchiveVariationThrowsNotFoundForUnknownID() async throws {
        do {
            try await repo.archiveVariation(id: UUID())
            XCTFail("expected RepositoryError.notFound")
        } catch {
            XCTAssertEqual(error as? RepositoryError, .notFound)
        }
    }
}
