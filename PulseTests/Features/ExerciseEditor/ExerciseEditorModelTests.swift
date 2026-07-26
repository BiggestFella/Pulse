import XCTest
@testable import Pulse

@MainActor
final class ExerciseEditorModelTests: XCTestCase {
    private var store: MockStore!
    private var repo: InMemoryExerciseRepository!

    override func setUp() async throws {
        store = MockStore()
        repo = InMemoryExerciseRepository(store: store)
    }

    private func model(_ intent: ExerciseEditorIntent) -> ExerciseEditorModel {
        ExerciseEditorModel(intent: intent, repo: repo, catalog: store.exercises)
    }

    // MARK: Prefill

    func testCreatePrefillsNameAndMuscleFromContext() {
        let m = model(.create(prefillName: "belt squat", prefillMuscle: .legs))
        XCTAssertEqual(m.name, "belt squat")
        XCTAssertEqual(m.muscleGroup, .legs)
    }

    func testCreateWithoutPrefillDefaultsToOther() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        XCTAssertEqual(m.name, "")
        XCTAssertEqual(m.muscleGroup, .other)
    }

    func testEditLoadsExistingValues() {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        XCTAssertEqual(m.name, existing.name)
        XCTAssertEqual(m.muscleGroup, MuscleGroup.from(catalog: existing.muscleGroup))
        XCTAssertEqual(m.notes, existing.notes ?? "")
        XCTAssertEqual(m.variations.count, existing.variations.count)
    }

    // MARK: Validation

    func testSaveDisabledUntilNameIsNonEmptyAfterTrimming() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        XCTAssertFalse(m.canSave)
        m.name = "   "
        XCTAssertFalse(m.canSave)
        m.name = "  Belt Squat  "
        XCTAssertTrue(m.canSave)
    }

    func testAddVariationIntentRequiresAVariationNameNotAnExerciseName() {
        let curated = store.exercises.first { !$0.isCustom }!
        let m = model(.addVariation(to: curated))
        XCTAssertFalse(m.canSave, "no variation typed yet")
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Smith")]
        XCTAssertTrue(m.canSave)
    }

    // MARK: Duplicate detection (warns, never blocks)

    func testDuplicateNameWarnsCaseAndWhitespaceInsensitivelyButStillSaves() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        m.name = "  bench press "
        XCTAssertEqual(m.duplicateWarning, "Bench Press")
        XCTAssertTrue(m.canSave, "a duplicate name is a warning, not an error")
    }

    func testNoDuplicateWarningForANewName() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        m.name = "Belt Squat Machine"
        XCTAssertNil(m.duplicateWarning)
    }

    func testEditDoesNotWarnAboutItself() {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        XCTAssertNil(m.duplicateWarning, "an exercise is not its own duplicate")
    }

    // MARK: Variation drafts

    func testAddAndRemoveVariationDrafts() {
        let m = model(.create(prefillName: "X", prefillMuscle: .chest))
        m.addVariationDraft()
        m.variations[0].name = "Barbell"
        m.addVariationDraft()
        m.variations[1].name = "Dumbbell"
        XCTAssertEqual(m.variations.count, 2)
        m.removeVariationDraft(at: 0)
        XCTAssertEqual(m.variations.map(\.name), ["Dumbbell"])
    }

    func testBlankVariationDraftsAreDroppedOnSave() async throws {
        let m = model(.create(prefillName: "Hammer Row", prefillMuscle: .back))
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: "Neutral"),
            ExerciseEditorModel.VariationDraft(name: "   "),
        ]
        let saved = try await m.save()
        XCTAssertEqual(saved.variations.map(\.name), ["Neutral"])
    }

    func testChoosingADefaultVariation() {
        let m = model(.create(prefillName: "X", prefillMuscle: .chest))
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: "A"),
            ExerciseEditorModel.VariationDraft(name: "B"),
        ]
        m.defaultVariationDraftID = m.variations[1].id
        XCTAssertEqual(m.defaultVariationDraftID, m.variations[1].id)
        // Removing the default clears it rather than leaving a dangling id.
        m.removeVariationDraft(at: 1)
        XCTAssertNil(m.defaultVariationDraftID)
    }

    // MARK: Save

    func testCreateSavesExerciseVariationsAndDefaultInOrder() async throws {
        let m = model(.create(prefillName: nil, prefillMuscle: .legs))
        m.name = "  Belt Squat  "
        m.notes = "  seat pin 4  "
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: " Machine ", equipment: "Belt"),
            ExerciseEditorModel.VariationDraft(name: "Landmine"),
        ]
        m.defaultVariationDraftID = m.variations[0].id

        let saved = try await m.save()

        XCTAssertEqual(saved.name, "Belt Squat", "name is trimmed")
        XCTAssertEqual(saved.muscleGroup, MuscleGroup.legs.rawValue)
        XCTAssertTrue(saved.isCustom)
        XCTAssertEqual(saved.variations.map(\.name), ["Machine", "Landmine"])
        XCTAssertEqual(saved.variations[0].equipment, "Belt")
        XCTAssertTrue(saved.variations.allSatisfy(\.isCustom))
        XCTAssertEqual(saved.defaultVariationID, saved.variations[0].id,
                       "default must resolve to a PERSISTED variation id (0019 composite FK)")

        // Round-trips through the repository, not just the return value.
        let reloaded = try await repo.fetchExercise(id: saved.id)
        XCTAssertEqual(reloaded?.name, "Belt Squat")
        XCTAssertEqual(reloaded?.notes, "seat pin 4")
        XCTAssertEqual(reloaded?.defaultVariationID, saved.variations[0].id)
    }

    func testAddVariationToCuratedExerciseLeavesTheExerciseUntouched() async throws {
        let curated = store.exercises.first { !$0.isCustom && $0.variations.count > 1 }!
        let before = curated.variations.count
        let m = model(.addVariation(to: curated))
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Smith", equipment: "Smith machine")]

        let saved = try await m.save()

        XCTAssertFalse(saved.isCustom, "a curated exercise must not become custom")
        XCTAssertEqual(saved.variations.count, before + 1)
        XCTAssertEqual(saved.defaultVariationID, curated.defaultVariationID,
                       "the user cannot change a curated exercise's default")
        XCTAssertTrue(saved.variations.last?.isCustom == true)
    }

    func testEditRenamesWithoutDroppingVariations() async throws {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        m.name = "Belt Squat (Machine)"
        let saved = try await m.save()
        XCTAssertEqual(saved.name, "Belt Squat (Machine)")
        XCTAssertEqual(saved.variations.count, existing.variations.count)
    }

    func testNotesOnlyEditOnACuratedExercise() async throws {
        let curated = store.exercises.first { !$0.isCustom }!
        let m = model(.addVariation(to: curated))
        m.notes = "pronated grip"
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Wide")]
        _ = try await m.save()
        let reloaded = try await repo.fetchExercise(id: curated.id)
        XCTAssertEqual(reloaded?.notes, "pronated grip")
    }

    func testArchive() async throws {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        try await m.archive()
        let reloaded = try await repo.fetchExercise(id: existing.id)
        XCTAssertNotNil(reloaded?.archivedAt)
        let catalog = try await repo.fetchCatalog()
        XCTAssertFalse(catalog.contains { $0.id == existing.id })
    }

    // MARK: Failure

    func testSaveFailureSurfacesErrorAndKeepsInput() async {
        let m = model(.create(prefillName: nil, prefillMuscle: .chest))
        m.name = "Belt Squat"
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Machine")]
        store.forceError = true

        do {
            _ = try await m.save()
            XCTFail("expected the forced error to propagate")
        } catch {
            XCTAssertNotNil(m.errorText)
            XCTAssertEqual(m.name, "Belt Squat", "a failed save must never discard typing")
            XCTAssertEqual(m.variations.count, 1)
            XCTAssertFalse(m.saving)
        }
    }

    /// PostgREST has no client-side transaction, so a save can fail part-way
    /// through with the exercise row already written. The Save button is the
    /// retry, so the sequence has to be idempotent.
    func testRetryingAFailedSaveUpdatesTheSameExerciseRatherThanCreatingASecond() async throws {
        let flaky = FlakyExerciseRepository(inner: repo)
        flaky.failNextVariationSave = true
        let m = ExerciseEditorModel(intent: .create(prefillName: "Hack Squat", prefillMuscle: .legs),
                                    repo: flaky, catalog: store.exercises)
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Machine")]
        m.defaultVariationDraftID = m.variations[0].id

        do {
            _ = try await m.save()
            XCTFail("expected the first attempt to fail at the variation write")
        } catch {}
        XCTAssertEqual(store.exercises.filter { $0.name == "Hack Squat" }.count, 1)

        let saved = try await m.save()
        XCTAssertEqual(store.exercises.filter { $0.name == "Hack Squat" }.count, 1,
                       "the retry upserts the row the failed attempt inserted")
        XCTAssertEqual(saved.variations.map(\.name), ["Machine"])
        XCTAssertEqual(saved.defaultVariationID, m.variations[0].id)
    }

    /// The first write of the sequence sends `default_variation_id` explicitly
    /// (nil included, so clearing a default is possible) — so on a retry it must
    /// carry the default an earlier attempt already stored rather than null it.
    func testARetryDoesNotClearADefaultAnEarlierAttemptAlreadyPersisted() async throws {
        let flaky = FlakyExerciseRepository(inner: repo)
        flaky.failNextNotesSave = true
        let m = ExerciseEditorModel(intent: .create(prefillName: "Hack Squat", prefillMuscle: .legs),
                                    repo: flaky, catalog: store.exercises)
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Machine")]
        m.defaultVariationDraftID = m.variations[0].id

        // Fails only at the last step, so the default is persisted by then.
        do {
            _ = try await m.save()
            XCTFail("expected the first attempt to fail at the notes write")
        } catch {}
        let midway = store.exercises.first { $0.name == "Hack Squat" }!
        XCTAssertEqual(midway.defaultVariationID, m.variations[0].id)

        // Retry, failing at the variation write so the default-carrying write
        // never runs: only the sequence's FIRST write touched the row.
        flaky.failNextVariationSave = true
        do {
            _ = try await m.save()
            XCTFail("expected the retry to fail at the variation write")
        } catch {}
        let after = store.exercises.first { $0.name == "Hack Squat" }!
        XCTAssertEqual(after.defaultVariationID, m.variations[0].id,
                       "a re-save must not clear a default that is already stored")
    }
}

/// Wraps the in-memory repository so one chosen step of the save sequence can be
/// made to fail, leaving the write partially applied the way a dropped
/// connection would. Each flag fires once, so the retry can succeed.
@MainActor
private final class FlakyExerciseRepository: ExerciseRepository {
    private let inner: InMemoryExerciseRepository
    var failNextVariationSave = false
    var failNextNotesSave = false

    init(inner: InMemoryExerciseRepository) { self.inner = inner }

    func fetchCatalog() async throws -> [Exercise] { try await inner.fetchCatalog() }
    func fetchExercises(muscleGroup: String) async throws -> [Exercise] {
        try await inner.fetchExercises(muscleGroup: muscleGroup)
    }
    func fetchExercise(id: Exercise.ID) async throws -> Exercise? {
        try await inner.fetchExercise(id: id)
    }
    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        try await inner.alternatives(for: exerciseID)
    }
    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        try await inner.saveExercise(exercise)
    }
    func archiveExercise(id: Exercise.ID) async throws { try await inner.archiveExercise(id: id) }
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        if failNextVariationSave {
            failNextVariationSave = false
            throw RepositoryError.forced
        }
        return try await inner.saveVariation(variation, exerciseID: exerciseID)
    }
    func archiveVariation(id: Variation.ID) async throws { try await inner.archiveVariation(id: id) }
    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        if failNextNotesSave {
            failNextNotesSave = false
            throw RepositoryError.forced
        }
        try await inner.saveNotes(text, for: exerciseID)
    }
}
