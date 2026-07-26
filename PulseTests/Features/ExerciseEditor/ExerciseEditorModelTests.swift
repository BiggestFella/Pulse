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

    /// A custom exercise with two persisted variations, the first of them the
    /// default — the shape the trash / default-clearing paths need. Built through
    /// the repository so the ids are real persisted ids.
    private func seedCustomExercise() async throws -> Exercise {
        let created = try await repo.saveExercise(
            Exercise(name: "Hack Squat", muscleGroup: "Legs", variations: [], isCustom: true))
        let machine = try await repo.saveVariation(
            Variation(name: "Machine", isCustom: true), exerciseID: created.id)
        _ = try await repo.saveVariation(
            Variation(name: "Landmine", isCustom: true), exerciseID: created.id)
        var withDefault = created
        withDefault.defaultVariationID = machine.id
        _ = try await repo.saveExercise(withDefault)
        return try await repo.fetchExercise(id: created.id)!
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

    /// Emptying an existing variation's name would make the save's diff read it as
    /// "deleted" and archive it server-side while its row is still on screen. The
    /// trash button is the only deletion path, so Save waits for the name.
    func testBlankingAnExistingVariationBlocksSaveUntilTheNameComesBack() async throws {
        let existing = try await seedCustomExercise()
        let m = model(.edit(existing))
        XCTAssertTrue(m.canSave)

        m.variations[0].name = "   "
        XCTAssertTrue(m.hasBlankedExistingVariation)
        XCTAssertFalse(m.canSave, "an emptied field is not a deletion")

        m.variations[0].name = "Machine"
        XCTAssertFalse(m.hasBlankedExistingVariation)
        XCTAssertTrue(m.canSave)
    }

    /// A blank *new* draft is harmless — `save()` drops it — so it must not block
    /// the way a blanked existing row does.
    func testABlankNewVariationDraftDoesNotBlockSave() async throws {
        let existing = try await seedCustomExercise()
        let m = model(.edit(existing))
        m.addVariationDraft()
        XCTAssertFalse(m.hasBlankedExistingVariation)
        XCTAssertTrue(m.canSave)
    }

    // MARK: Duplicate detection (warns, never blocks)

    func testDuplicateNameWarnsCaseInsensitivelyOnTheTrimmedNameButStillSaves() {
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

    /// The warning exists to stop a user unknowingly creating a second copy of
    /// something, so it is a `.create`-only affordance — an `.edit` never warns,
    /// which also covers "an exercise is not its own duplicate".
    func testEditNeverWarnsAboutDuplicateNames() {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        XCTAssertNil(m.duplicateWarning)
        m.name = "Bench Press"
        XCTAssertNil(m.duplicateWarning)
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
        // A name no seeded exercise has: the duplicate-warning path has its own
        // tests and must not be exercised silently here.
        let m = model(.create(prefillName: nil, prefillMuscle: .legs))
        m.name = "  Sissy Squat  "
        m.notes = "  seat pin 4  "
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: " Machine ", equipment: "Belt"),
            ExerciseEditorModel.VariationDraft(name: "Landmine"),
        ]
        m.defaultVariationDraftID = m.variations[0].id

        let saved = try await m.save()

        XCTAssertEqual(saved.name, "Sissy Squat", "name is trimmed")
        XCTAssertEqual(saved.muscleGroup, MuscleGroup.legs.rawValue)
        XCTAssertTrue(saved.isCustom)
        XCTAssertEqual(saved.variations.map(\.name), ["Machine", "Landmine"])
        XCTAssertEqual(saved.variations[0].equipment, "Belt")
        XCTAssertTrue(saved.variations.allSatisfy(\.isCustom))
        XCTAssertEqual(saved.defaultVariationID, saved.variations[0].id,
                       "default must resolve to a PERSISTED variation id (0019 composite FK)")

        // Round-trips through the repository, not just the return value.
        let reloaded = try await repo.fetchExercise(id: saved.id)
        XCTAssertEqual(reloaded?.name, "Sissy Squat")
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

    /// Spec decision 3: "notes on any exercise, curated included". `.addVariation`
    /// is the only intent a curated exercise can reach (`.edit` stays gated on
    /// `isCustom`), so a genuinely notes-only save has to be possible through it —
    /// no variation draft at all. This test used to add a `VariationDraft(name:
    /// "Wide")`, which meant it passed while the requirement was broken: `canSave`
    /// required a non-blank variation, so annotating a built-in movement forced the
    /// user to invent a variation that then polluted every pick list for it.
    func testNotesOnlyEditOnACuratedExercise() async throws {
        let curated = store.exercises.first { !$0.isCustom }!
        let variationsBefore = curated.variations.count
        let m = model(.addVariation(to: curated))
        XCTAssertFalse(m.canSave, "an untouched sheet has nothing to save")

        m.notes = "pronated grip"
        XCTAssertTrue(m.canSave, "a changed note is enough on its own")
        XCTAssertTrue(m.variations.isEmpty, "precondition: no variation draft")

        _ = try await m.save()
        let reloaded = try await repo.fetchExercise(id: curated.id)
        XCTAssertEqual(reloaded?.notes, "pronated grip")
        XCTAssertEqual(reloaded?.variations.count, variationsBefore,
                       "a notes-only save must not invent a variation")
    }

    /// The other half of the same rule: a variation on its own still saves with no
    /// note, and clearing a note is a change too.
    func testCuratedExerciseStillSavesAVariationWithoutANote() async throws {
        let curated = store.exercises.first { !$0.isCustom && $0.notes == nil }!
        let m = model(.addVariation(to: curated))
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Wide")]
        XCTAssertTrue(m.canSave)
        XCTAssertFalse(m.notesChanged)
        _ = try await m.save()
        let reloaded = try await repo.fetchExercise(id: curated.id)
        XCTAssertTrue(reloaded?.variations.contains { $0.name == "Wide" } ?? false)
        XCTAssertNil(reloaded?.notes)
    }

    /// Clearing an existing note is a notes-only change as much as adding one.
    func testClearingTheNoteOnACustomExerciseIsSaveableWithNoVariationDraft() async throws {
        let noted = store.exercises.first { $0.notes?.isEmpty == false }!
        let m = model(.addVariation(to: noted))
        XCTAssertFalse(m.canSave)
        m.notes = ""
        XCTAssertTrue(m.canSave)
        _ = try await m.save()
        let reloaded = try await repo.fetchExercise(id: noted.id)
        XCTAssertNil(reloaded?.notes)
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
        let m = ExerciseEditorModel(
            intent: .create(prefillName: "Pendulum Squat", prefillMuscle: .legs),
            repo: flaky, catalog: store.exercises)
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Machine")]
        m.defaultVariationDraftID = m.variations[0].id

        do {
            _ = try await m.save()
            XCTFail("expected the first attempt to fail at the variation write")
        } catch {}
        XCTAssertEqual(store.exercises.filter { $0.name == "Pendulum Squat" }.count, 1)

        let saved = try await m.save()
        XCTAssertEqual(store.exercises.filter { $0.name == "Pendulum Squat" }.count, 1,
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
        let m = ExerciseEditorModel(
            intent: .create(prefillName: "Pendulum Squat", prefillMuscle: .legs),
            repo: flaky, catalog: store.exercises)
        m.notes = "seat pin 4"        // so the note write (which fails) happens
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Machine")]
        m.defaultVariationDraftID = m.variations[0].id

        // Fails after the default-carrying write, so the default is stored.
        do {
            _ = try await m.save()
            XCTFail("expected the first attempt to fail at the notes write")
        } catch {}
        let midway = store.exercises.filter { $0.name == "Pendulum Squat" }
        XCTAssertEqual(midway.count, 1)
        XCTAssertEqual(midway[0].defaultVariationID, m.variations[0].id)

        // Retry, failing at the variation write so the default-carrying write
        // never runs: only the sequence's FIRST write touched the row. Asserted
        // on the row count as well as the value, so this still fails if a retry
        // sidesteps the whole question by inserting a second exercise.
        //
        // The retry needs a variation write to fail at, and "Machine" no longer
        // provides one: it was persisted and adopted by the first attempt, so
        // `needsWrite` correctly skips it. A fresh draft supplies one. (Same
        // technique as `testARetryDoesNotResurrectADefaultThisSaveAlreadyCleared`.)
        m.addVariationDraft()
        m.variations[1].name = "Belt"
        flaky.failNextVariationSave = true
        do {
            _ = try await m.save()
            XCTFail("expected the retry to fail at the variation write")
        } catch {}
        let after = store.exercises.filter { $0.name == "Pendulum Squat" }
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after[0].defaultVariationID, m.variations[0].id,
                       "a re-save must not clear a default that is already stored")
    }

    // MARK: Server-generated ids (0022's BEFORE INSERT trigger)

    /// Curated catalog ids are publicly derivable, so `0022_custom_exercises.sql`
    /// takes id selection away from the client: a user-owned row lands at an id
    /// the server mints. Everything the editor does after the first write has to
    /// address that id, not the one it suggested.
    func testTheEditorAdoptsTheIDsTheServerMintsForItsRows() async throws {
        let flaky = FlakyExerciseRepository(inner: repo)
        flaky.mintsServerIDs = true
        let m = ExerciseEditorModel(
            intent: .create(prefillName: "Pendulum Squat", prefillMuscle: .legs),
            repo: flaky, catalog: store.exercises)
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Machine")]
        let suggestedVariationID = m.variations[0].id
        m.defaultVariationDraftID = suggestedVariationID

        let saved = try await m.save()

        XCTAssertNotEqual(saved.variations[0].id, suggestedVariationID,
                          "the server, not the client, chose the id")
        XCTAssertEqual(m.variations[0].id, saved.variations[0].id,
                       "the draft adopts the id its write returned")
        XCTAssertEqual(m.defaultVariationDraftID, saved.variations[0].id,
                       "and so does the default the user starred before the save")
        XCTAssertEqual(saved.defaultVariationID, saved.variations[0].id,
                       "the stored default must be a PERSISTED variation id (0019 composite FK)")
    }

    /// One `save()` is five writes with no transaction around them, and with the
    /// server minting ids a client-chosen id is no longer a usable retry key: only
    /// adopting what each write returned keeps the retry on the same rows. Whichever
    /// step fails first, the second Save must converge on exactly one exercise
    /// carrying exactly the intended variations — never a second, orphaned row.
    func testARetryConvergesOnOneExerciseWhicheverStepFailedFirst() async throws {
        enum FailingStep: String, CaseIterable {
            case exerciseRow, variationWrite, defaultWrite, noteWrite
        }

        for step in FailingStep.allCases {
            let store = MockStore()
            let repo = InMemoryExerciseRepository(store: store)
            let flaky = FlakyExerciseRepository(inner: repo)
            flaky.mintsServerIDs = true
            switch step {
            case .exerciseRow:    flaky.failExerciseSaveOnAttempt = 1
            case .variationWrite: flaky.failNextVariationSave = true
            case .defaultWrite:   flaky.failExerciseSaveOnAttempt = 2
            case .noteWrite:      flaky.failNextNotesSave = true
            }

            let m = ExerciseEditorModel(
                intent: .create(prefillName: "Pendulum Squat", prefillMuscle: .legs),
                repo: flaky, catalog: store.exercises)
            m.notes = "seat pin 4"
            m.variations = [
                ExerciseEditorModel.VariationDraft(name: "Machine"),
                ExerciseEditorModel.VariationDraft(name: "Landmine"),
            ]
            m.defaultVariationDraftID = m.variations[0].id

            do {
                _ = try await m.save()
                XCTFail("expected the \(step.rawValue) step to fail")
            } catch {}

            let saved = try await m.save()

            XCTAssertEqual(store.exercises.filter { $0.name == "Pendulum Squat" }.count, 1,
                           "\(step.rawValue): the retry must not orphan the first attempt's row")
            XCTAssertEqual(saved.variations.filter { $0.archivedAt == nil }.map(\.name),
                           ["Machine", "Landmine"], "\(step.rawValue)")
            XCTAssertEqual(saved.defaultVariationID,
                           saved.variations.first { $0.name == "Machine" }?.id,
                           "\(step.rawValue)")
            XCTAssertEqual(saved.notes, "seat pin 4", "\(step.rawValue)")
        }
    }

    // MARK: Removing variations (delete means archive)

    func testTrashingAnExistingVariationArchivesIt() async throws {
        let existing = try await seedCustomExercise()
        let m = model(.edit(existing))
        m.removeVariationDraft(at: 1)          // "Landmine"

        let saved = try await m.save()

        XCTAssertNotNil(saved.variations.first { $0.name == "Landmine" }?.archivedAt,
                        "delete means archive: the row survives so logged sets still render")
        XCTAssertNil(saved.variations.first { $0.name == "Machine" }?.archivedAt,
                     "a variation the user kept is untouched")
    }

    func testTrashingTheDefaultVariationClearsTheStoredDefault() async throws {
        let existing = try await seedCustomExercise()
        let m = model(.edit(existing))
        XCTAssertEqual(m.defaultVariationDraftID, existing.defaultVariationID)
        m.removeVariationDraft(at: 0)          // the default, "Machine"

        let saved = try await m.save()

        XCTAssertNil(saved.defaultVariationID,
                     "a default pointing at an archived variation resolves to nothing")
        XCTAssertNotNil(saved.variations.first { $0.name == "Machine" }?.archivedAt)
    }

    func testRetryAfterAFailedArchiveCompletesTheRemoval() async throws {
        let existing = try await seedCustomExercise()
        let flaky = FlakyExerciseRepository(inner: repo)
        flaky.failNextVariationArchive = true
        let m = ExerciseEditorModel(intent: .edit(existing), repo: flaky, catalog: store.exercises)
        m.removeVariationDraft(at: 1)

        do {
            _ = try await m.save()
            XCTFail("expected the archive step to fail")
        } catch {}
        let midway = try await repo.fetchExercise(id: existing.id)!
        XCTAssertNil(midway.variations.first { $0.name == "Landmine" }?.archivedAt,
                     "the failed last step leaves it merely un-archived")

        let saved = try await m.save()
        XCTAssertNotNil(saved.variations.first { $0.name == "Landmine" }?.archivedAt)
    }

    /// The mirror of `testARetryDoesNotClearADefaultAnEarlierAttemptAlreadyPersisted`:
    /// a retry must not *restore* a default this save already cleared. The first
    /// write of the sequence sends `default_variation_id` explicitly, so if it fell
    /// back to the value the editor loaded, a save that failed after clearing the
    /// default would silently resurrect it.
    func testARetryDoesNotResurrectADefaultThisSaveAlreadyCleared() async throws {
        let existing = try await seedCustomExercise()
        let flaky = FlakyExerciseRepository(inner: repo)
        flaky.failNextVariationArchive = true
        let m = ExerciseEditorModel(intent: .edit(existing), repo: flaky, catalog: store.exercises)
        m.removeVariationDraft(at: 0)          // the default, "Machine"

        do {
            _ = try await m.save()
            XCTFail("expected the archive step to fail")
        } catch {}
        let midway = try await repo.fetchExercise(id: existing.id)!
        XCTAssertNil(midway.defaultVariationID,
                     "the default-carrying write lands before the archive step fails")

        // The retry has to fail *between* its first write and the later
        // default-carrying write, because that second write would otherwise
        // correct a wrong first write and hide the bug. A new variation draft
        // gives the retry a variation write to fail at.
        m.addVariationDraft()
        m.variations[1].name = "Belt"
        flaky.failNextVariationSave = true
        do {
            _ = try await m.save()
            XCTFail("expected the retry to fail at the variation write")
        } catch {}
        let afterRetry = try await repo.fetchExercise(id: existing.id)!
        XCTAssertNil(afterRetry.defaultVariationID,
                     "a retry re-sends its own intent — it must not restore the cleared default")

        let saved = try await m.save()
        XCTAssertNil(saved.defaultVariationID)
        XCTAssertNotNil(saved.variations.first { $0.name == "Machine" }?.archivedAt)
    }

    /// The removal diff has to cover what this editor *persisted*, not only what
    /// it loaded — and a `.create` loads nothing. Repro: create with two
    /// variations, fail at the note step (both variations already written), trash
    /// both, Save. Before the fix the retry reported success and left both rows
    /// live in every pick list.
    func testAPartFailedCreateArchivesTheVariationsTheUserThenTrashed() async throws {
        let flaky = FlakyExerciseRepository(inner: repo)
        flaky.mintsServerIDs = true
        flaky.failNextNotesSave = true
        let m = ExerciseEditorModel(
            intent: .create(prefillName: "Pendulum Squat", prefillMuscle: .legs),
            repo: flaky, catalog: store.exercises)
        m.notes = "seat pin 4"
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: "Machine"),
            ExerciseEditorModel.VariationDraft(name: "Landmine"),
        ]

        do {
            _ = try await m.save()
            XCTFail("expected the first attempt to fail at the notes write")
        } catch {}
        let midway = store.exercises.first { $0.name == "Pendulum Squat" }
        XCTAssertEqual(midway?.variations.map(\.name), ["Machine", "Landmine"],
                       "both variations are already persisted when the save fails")

        // The user changes their mind and trashes both, then Saves again.
        m.removeVariationDraft(at: 1)
        m.removeVariationDraft(at: 0)
        let saved = try await m.save()

        XCTAssertEqual(flaky.variationArchives, 2)
        XCTAssertEqual(saved.variations.count, 2, "delete means archive: the rows survive")
        XCTAssertTrue(saved.variations.allSatisfy { $0.archivedAt != nil },
                      "a save that reports success must leave nothing the user deleted live")
    }

    /// The `isCustom` guard `saveExerciseRow` and `saveDefaultVariationIfNeeded`
    /// already carry. `.edit` of a curated exercise is unreachable from today's UI
    /// and RLS would reject the write anyway — but a rejection *throws*, and
    /// "Save is the retry" then means a sheet that can never close. Refuse locally
    /// instead. Asserted on the call count so a mock-backed test can't quietly
    /// archive a curated variation.
    func testEditOfACuratedExerciseArchivesNothing() async throws {
        let curated = store.exercises.first { !$0.isCustom && $0.variations.count > 1 }!
        let flaky = FlakyExerciseRepository(inner: repo)
        let m = ExerciseEditorModel(intent: .edit(curated), repo: flaky, catalog: store.exercises)
        m.removeVariationDraft(at: 0)

        _ = try await m.save()

        XCTAssertEqual(flaky.variationArchives, 0)
        let reloaded = try await repo.fetchExercise(id: curated.id)!
        XCTAssertTrue(reloaded.variations.allSatisfy { $0.archivedAt == nil },
                      "a curated variation is not the user's to archive")
    }

    /// A guard-rail: `.addVariation` loads no existing variation as a draft, so
    /// the removal diff is empty by construction today. Asserted on the call
    /// count as well as the state, so that if the view ever loads the parent's
    /// variations into `variations`, it fails here rather than silently archiving
    /// a curated exercise's whole variation list.
    func testAddVariationArchivesNothing() async throws {
        let curated = store.exercises.first { !$0.isCustom && $0.variations.count > 1 }!
        let flaky = FlakyExerciseRepository(inner: repo)
        let m = ExerciseEditorModel(intent: .addVariation(to: curated),
                                    repo: flaky, catalog: store.exercises)
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Smith")]

        let saved = try await m.save()

        XCTAssertEqual(flaky.variationArchives, 0)
        XCTAssertTrue(saved.variations.allSatisfy { $0.archivedAt == nil })
    }

    // MARK: Writes the editor must NOT make

    /// The workout / program / folder graphs don't embed `exercise_notes`, so an
    /// exercise arriving from one of those carries `notes == nil` even when the
    /// user has a note. Writing the untouched field back would delete it.
    func testAnUntouchedNoteIsNeverRewritten() async throws {
        let curated = store.exercises.first { !$0.isCustom }!
        try await repo.saveNotes("seat pin 4", for: curated.id)
        // `curated` was captured before that write, so it carries notes == nil,
        // exactly like an exercise from a graph with no note embed.
        let m = model(.addVariation(to: curated))
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Smith")]

        _ = try await m.save()

        let reloaded = try await repo.fetchExercise(id: curated.id)
        XCTAssertEqual(reloaded?.notes, "seat pin 4", "an unedited note must survive a save")
    }

    func testARenameDoesNotRewriteUnchangedVariations() async throws {
        let existing = try await seedCustomExercise()
        let flaky = FlakyExerciseRepository(inner: repo)
        let m = ExerciseEditorModel(intent: .edit(existing), repo: flaky, catalog: store.exercises)
        m.name = "Hack Squat (Machine)"

        _ = try await m.save()

        XCTAssertEqual(flaky.variationSaves, 0,
                       "unchanged variations are not re-upserted, each re-asserting ownership")
    }

    func testArchiveRefusesAnExerciseTheUserDoesNotOwn() async throws {
        let curated = store.exercises.first { !$0.isCustom }!
        let m = model(.edit(curated))
        XCTAssertFalse(m.canArchive)

        try await m.archive()

        let reloaded = try await repo.fetchExercise(id: curated.id)
        XCTAssertNil(reloaded?.archivedAt, "only the user's own exercises can be archived")
    }
}
