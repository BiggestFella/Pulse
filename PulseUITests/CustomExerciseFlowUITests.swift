import XCTest

/// Acceptance coverage for the five spec criteria of custom exercises and
/// variations. Navigation identifiers mirror `LibraryTabTests` /
/// `ExerciseDetailUITests` / `CreateWizardUITests` — reuse, don't invent.
///
/// Two constraints shape every test here:
///
/// 1. XCUITest will not auto-scroll a SwiftUI `ScrollView`, and neither the
///    Library catalog nor the editor body is lazy — off-screen rows exist but
///    are not hittable. So: type a search term to bring `picker-create-exercise`
///    into view, and `swipeUp` until a row below the fold is reachable.
/// 2. Nothing here starts a workout, so nothing depends on which workout "today"
///    resolves to.
///
/// Sheet sequencing: the workout builder and the Library dismiss the picker /
/// chooser first and promote a pending editor intent in its `onDismiss` — two
/// `.sheet`s on one view can never both be up — so the editor arrives one
/// presentation *after* the sheet that asked for it.
final class CustomExerciseFlowUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    // MARK: - Harness

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"]   // pin to the in-memory mock world
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 8))
        return app
    }

    /// Swipes the current scroll view until `element` is actually reachable.
    /// Returns whether it got there, so callers can assert either way.
    @discardableResult
    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement,
                          swipes: Int = 10) -> Bool {
        if element.exists && element.isHittable { return true }
        for _ in 0..<swipes {
            app.swipeUp()
            if element.exists && element.isHittable { return true }
        }
        return element.exists && element.isHittable
    }

    /// The editor is up once its Save button is on screen. Asserting on the
    /// footer rather than the `exercise-editor` container keeps this honest for
    /// `.addVariation`, which renders no name field at all.
    private func waitForEditor(_ app: XCUIApplication,
                               _ message: String = "the exercise editor should present") {
        XCTAssertTrue(app.buttons["exercise-editor-save"].waitForExistence(timeout: 10), message)
        XCTAssertTrue(app.descendants(matching: .any)["exercise-editor"].exists,
                      "the editor container identifier should survive onto the sheet")
    }

    /// Library → Exercises chip → the named exercise's detail screen. The catalog
    /// is one long non-lazy list, so rows past the fold need scrolling to.
    private func openExercise(_ app: XCUIApplication, _ name: String) {
        let chip = app.buttons["chip.exercises"]
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        chip.tap()
        let row = app.buttons["library.exercise.\(name)"]
        XCTAssertTrue(row.waitForExistence(timeout: 8), "row \(name) should exist")
        XCTAssertTrue(scrollTo(app, row), "row \(name) should be reachable")
        row.tap()
        XCTAssertTrue(app.staticTexts["exdetail.title"].waitForExistence(timeout: 8))
    }

    /// Opens the detail screen's overflow menu and taps one of its items. Menu
    /// content is matched by identifier where SwiftUI surfaces it and by label
    /// otherwise — both address the same button.
    private func tapDetailMenu(_ app: XCUIApplication, id: String, label: String) {
        let menu = app.buttons["exdetail.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let byID = app.buttons[id]
        if byID.waitForExistence(timeout: 3) { byID.tap(); return }
        let byLabel = app.buttons[label]
        XCTAssertTrue(byLabel.waitForExistence(timeout: 3), "menu item \(label) should exist")
        byLabel.tap()
    }

    /// The full wizard path to a workout editor — the same sequence
    /// `CreateWizardUITests` uses.
    private func createWorkout(_ app: XCUIApplication, named workoutName: String,
                               target: String) {
        app.buttons["library.create"].tap()
        let workoutPick = app.buttons["create.workout"]
        XCTAssertTrue(workoutPick.waitForExistence(timeout: 8))
        workoutPick.tap()

        let name = app.textFields["wizard.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap(); name.typeText(workoutName)
        app.buttons["wizard.continue"].tap()            // → Targets
        app.buttons["wizard.target-\(target)"].tap()
        app.buttons["wizard.continue"].tap()            // → Schedule
        app.buttons["wizard.repeat-day-1"].tap()
        app.buttons["wizard.continue"].tap()            // → Folder
        app.buttons["wizard.folder.root"].tap()
        app.buttons["wizard.continue"].tap()            // Create → editor

        XCTAssertTrue(app.textFields["workout-name"].waitForExistence(timeout: 10))
    }

    private func openPicker(_ app: XCUIApplication) {
        app.buttons["add-exercise"].tap()
        XCTAssertTrue(app.staticTexts["eyebrow-ADD EXERCISE"].waitForExistence(timeout: 8))
    }

    /// Typing narrows the list to nothing, which is what brings the create row —
    /// pinned to the end of the list — on screen.
    private func searchPicker(_ app: XCUIApplication, _ term: String) {
        let search = app.textFields["exercise-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap(); search.typeText(term)
    }

    /// The notes field is a vertical-axis `TextField`, which UIKit may back with
    /// either a text field or a text view depending on line count.
    private func notesField(_ app: XCUIApplication) -> XCUIElement {
        let field = app.textFields["exercise-editor-notes"]
        if field.exists { return field }
        let view = app.textViews["exercise-editor-notes"]
        return view.exists ? view : field
    }

    // MARK: - AC1 — create from the builders' picker

    func testCreateFromPickerPrefillsSearchTextAndAddsToTheWorkout() {
        let app = launch()
        createWorkout(app, named: "Picker Create WO", target: "Chest")
        openPicker(app)
        searchPicker(app, "Belt Squat Machine")

        let createRow = app.buttons["picker-create-exercise"]
        XCTAssertTrue(createRow.waitForExistence(timeout: 8))
        createRow.tap()

        // The picker dismisses first; the editor is promoted in its onDismiss.
        waitForEditor(app)
        XCTAssertEqual(app.textFields["exercise-editor-name"].value as? String,
                       "Belt Squat Machine", "the search text prefills the name")

        app.buttons["exercise-editor-save"].tap()

        // Saved, resolved through the reloaded catalog, and appended to the
        // workout under construction.
        XCTAssertTrue(app.buttons["exercise-row-Belt Squat Machine"]
            .waitForExistence(timeout: 10),
                      "the new exercise should land in the workout being built")
    }

    // MARK: - AC2 — create from Library, appears under BROWSE EXERCISES

    func testCreateFromLibraryAppearsInBrowseExercises() {
        let app = launch()
        app.buttons["library.create"].tap()
        let pick = app.buttons["create.exercise"]
        XCTAssertTrue(pick.waitForExistence(timeout: 8))
        pick.tap()

        // Chooser dismisses, then the editor sheet presents (not pushed).
        waitForEditor(app)
        let name = app.textFields["exercise-editor-name"]
        name.tap(); name.typeText("Chest Press Machine")
        app.buttons["exercise-editor-muscle-Chest"].tap()
        app.buttons["exercise-editor-save"].tap()

        // Saving from Library pushes the new exercise's detail screen.
        let title = app.staticTexts["exdetail.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Chest Press Machine.")
        app.buttons["exdetail.back"].tap()

        let chip = app.buttons["chip.exercises"]
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        chip.tap()
        let row = app.buttons["library.exercise.Chest Press Machine"]
        XCTAssertTrue(row.waitForExistence(timeout: 8),
                      "a Library-created exercise belongs in its muscle group")
        XCTAssertTrue(scrollTo(app, row), "the new row should be reachable in BROWSE EXERCISES")
        // AC2's "with a Custom marker": the badge itself, and the fact that it is
        // announced as part of the row (these `.plain` row Buttons keep their
        // child text addressable as well as folding it into the row's label).
        XCTAssertTrue(app.staticTexts["library.custom.Chest Press Machine"].exists,
                      "a user-created exercise is marked CUSTOM in browse")
        XCTAssertTrue(row.label.contains("CUSTOM"),
                      "the marker should be announced with the row")
    }

    // MARK: - AC3 — a custom variation on a CURATED exercise

    func testAddVariationToCuratedExerciseShowsAsAVariationPill() {
        let app = launch()
        openExercise(app, "Bench Press")   // curated, 3 variations

        // Cancel first: the editor's footer buttons were both reported as
        // `exercise-editor` until the accessibility-container fix, and Cancel is
        // the half of that regression nothing else exercises.
        tapDetailMenu(app, id: "exdetail.addVariation", label: "Add variation")
        waitForEditor(app)
        app.buttons["exercise-editor-cancel"].tap()
        XCTAssertTrue(app.staticTexts["exdetail.title"].waitForExistence(timeout: 8),
                      "Cancel should dismiss the editor back to the detail screen")

        tapDetailMenu(app, id: "exdetail.addVariation", label: "Add variation")
        waitForEditor(app)

        // `.addVariation` opens with one empty row ready.
        let field = app.textFields["exercise-editor-variation-name-0"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap(); field.typeText("Floor")
        app.buttons["exercise-editor-save"].tap()

        // The detail screen re-reads and renders the new variation as a pill.
        XCTAssertTrue(app.buttons["exdetail.pill.Floor"].waitForExistence(timeout: 10),
                      "a variation added to a curated exercise should show for it")

        // …and, the surface the spec actually names, in the picker's variation
        // menu — which is what `selectableVariations` feeds. A fresh workout,
        // because the sample "Push" already contains Bench Press and the picker
        // disables rows that are already added.
        app.buttons["exdetail.back"].tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 8))
        createWorkout(app, named: "Variation WO", target: "Chest")
        openPicker(app)
        searchPicker(app, "Bench Press")
        let benchRow = app.buttons["picker-row-Bench Press"]
        XCTAssertTrue(benchRow.waitForExistence(timeout: 8))
        benchRow.tap()                                   // selects; reveals the variation menu
        let varMenu = app.buttons["picker-variation-Bench Press"]
        XCTAssertTrue(varMenu.waitForExistence(timeout: 8))
        varMenu.tap()
        XCTAssertTrue(app.buttons["Floor"].waitForExistence(timeout: 8),
                      "the new variation should be selectable in the picker's menu")
    }

    // MARK: - Spec entry point 4 — create from the live workout's Swap sheet

    /// The only two-deep modal stack in the feature: the editor presents on top
    /// of the Swap sheet, and saving brings both down. Asserting that the live
    /// controls come back is the point — a stuck modal here blocks an
    /// in-progress workout.
    func testCreateFromSwapSheetSwapsToTheNewExercise() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"]
        app.launch()
        XCTAssertTrue(app.buttons["today.hero.start"].waitForExistence(timeout: 8))
        app.buttons["today.hero.start"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 8))
        app.buttons["pre.begin"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 8))

        app.buttons["active.chip.swap"].tap()
        // A name the mock swap catalog doesn't hold, so this is independent of
        // which workout "today" resolves to.
        searchPicker(app, "Trap Bar Deadlift")
        let createRow = app.buttons["picker-create-exercise"]
        XCTAssertTrue(createRow.waitForExistence(timeout: 8))
        createRow.tap()

        waitForEditor(app)
        XCTAssertEqual(app.textFields["exercise-editor-name"].value as? String,
                       "Trap Bar Deadlift", "the search text prefills the name")
        app.buttons["exercise-editor-save"].tap()

        // Both levels come down and the swap applies by value — the swap catalog
        // is a read-only seam that never sees the editor's write.
        let name = app.staticTexts["active.exerciseName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let swapped = expectation(for: NSPredicate(format: "label == %@", "Trap Bar Deadlift."),
                                  evaluatedWith: name)
        wait(for: [swapped], timeout: 10)
        // Nothing is stuck behind a half-dismissed sheet.
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["active.log"].isHittable,
                      "the live workout must be interactive again after both sheets dismiss")
    }

    // MARK: - AC4 — notes on a curated exercise persist and re-read

    func testNotesOnCuratedExercisePersist() {
        let app = launch()
        openExercise(app, "Bench Press")

        tapDetailMenu(app, id: "exdetail.addVariation", label: "Add variation")
        waitForEditor(app)

        // Deliberately notes-only: nothing is typed into the variation fields.
        // Spec decision 3 is notes on any exercise, curated included, and
        // `.addVariation` is the only intent a curated exercise can reach — so if
        // Save needs a variation name here, annotating a built-in movement forces
        // the user to invent a variation that then pollutes every pick list for it.
        // This test used to type "Wide" first and so proved nothing about decision 3.
        var notes = notesField(app)
        if !notes.isHittable { app.swipeUp(); notes = notesField(app) }
        XCTAssertTrue(notes.waitForExistence(timeout: 8))
        notes.tap(); notes.typeText("elbows tucked")

        let save = app.buttons["exercise-editor-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(save.isEnabled,
                      "a changed note must be saveable on a curated exercise with no variation")
        save.tap()

        let rendered = app.staticTexts["exdetail.notes"]
        XCTAssertTrue(rendered.waitForExistence(timeout: 10),
                      "a note saved on a curated exercise should re-read on its detail")
        XCTAssertEqual(rendered.label, "elbows tucked")

        // …and no variation was invented on the way: Bench Press keeps exactly its
        // three curated pills (plus "All"), with no "Wide" among them.
        XCTAssertFalse(app.buttons["exdetail.pill.Wide"].exists,
                       "a notes-only save must not add a variation")
    }

    // MARK: - AC5 — archiving removes it from pick lists…

    func testArchivedCustomExerciseLeavesLibraryAndThePicker() {
        let app = launch()
        // "Belt Squat" is SampleData's seeded custom exercise (Legs).
        openExercise(app, "Belt Squat")

        tapDetailMenu(app, id: "exdetail.edit", label: "Edit exercise")
        waitForEditor(app)
        let archive = app.buttons["exercise-editor-archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollTo(app, archive), "Archive sits below the editor's fold")
        archive.tap()

        // Archiving dismisses the detail screen back to the Library catalog.
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["library.exercise.Belt Squat"].waitForExistence(timeout: 3),
                       "an archived exercise must not appear in Library browse")

        // …and out of the builders' picker.
        app.buttons["chip.all"].tap()
        let push = app.buttons["workout.Push"]
        XCTAssertTrue(push.waitForExistence(timeout: 8))
        push.tap()
        let edit = app.buttons["workoutDetail.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        edit.tap()
        XCTAssertTrue(app.textFields["workout-name"].waitForExistence(timeout: 10))
        openPicker(app)
        app.buttons["picker-filter-All"].tap()
        searchPicker(app, "Belt Squat")
        // The create row proves the (now empty) filtered list actually rendered.
        XCTAssertTrue(app.buttons["picker-create-exercise"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["picker-row-Belt Squat"].exists,
                       "an archived exercise must not appear in pick lists")
    }

    // MARK: - AC5 — …while a workout already using it still renders

    func testWorkoutUsingAnArchivedExerciseStillRenders() {
        let app = launch()
        createWorkout(app, named: "Belt WO", target: "Legs")
        openPicker(app)
        searchPicker(app, "Belt Squat")
        let row = app.buttons["picker-row-Belt Squat"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        // The picker's twin of the Library marker.
        XCTAssertTrue(app.staticTexts["picker-custom-Belt Squat"].exists,
                      "the picker marks a user-created exercise")
        XCTAssertTrue(row.label.contains("CUSTOM"),
                      "the marker should be announced with the row")
        row.tap()
        app.buttons["picker-confirm"].tap()
        XCTAssertTrue(app.buttons["exercise-row-Belt Squat"].waitForExistence(timeout: 8))
        app.buttons["builder-primary"].tap()            // Save workout →

        // Back in the Library: archive the exercise the saved workout prescribes.
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 10))
        openExercise(app, "Belt Squat")
        tapDetailMenu(app, id: "exdetail.edit", label: "Edit exercise")
        waitForEditor(app)
        let archive = app.buttons["exercise-editor-archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollTo(app, archive))
        archive.tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 10))

        // The workout that already prescribes it still renders its name.
        app.buttons["chip.all"].tap()
        let workout = app.buttons["workout.Belt WO"]
        XCTAssertTrue(workout.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollTo(app, workout))
        workout.tap()
        XCTAssertTrue(app.descendants(matching: .any)["workoutDetail.row.Belt Squat"]
            .waitForExistence(timeout: 10),
                      "archiving must not blank an exercise a workout already uses")
    }
}
