import XCTest

/// XCUITest coverage for per-exercise tempo (spec: 2026-06-19-exercise-tempo-spec;
/// BAK-69 shipped the feature, BAK-70 closes the UI-test gap). Three surfaces:
/// builder capture via the tempo picker, the live-workout cue, and the plan-side chip.
///
/// Runs against the in-memory mock world (`-uiMock`), where `SampleData`'s "Push"
/// workout seeds a 3-1-1-0 tempo on Bench Press. Navigation goes through the Library
/// (Push → detail), never Today's date-resolved hero, so the tests are
/// date-independent (BAK-66 / the active-flow date-fragility class of bug).
final class TempoUITests: XCTestCase {

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"]   // pin to the in-memory mock world
        app.launch()
        return app
    }

    /// Library → the seeded "Push" workout's detail screen.
    private func openPushDetail(_ app: XCUIApplication) {
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 5))
        let push = app.buttons["workout.Push"]
        XCTAssertTrue(push.waitForExistence(timeout: 5))
        push.tap()
        XCTAssertTrue(app.staticTexts["workoutDetail.title"].waitForExistence(timeout: 5))
    }

    /// Library → Push → Edit → the workout editor (hydrated).
    private func openPushEditor(_ app: XCUIApplication) {
        openPushDetail(app)
        app.buttons["workoutDetail.edit"].tap()
        XCTAssertTrue(app.textFields["workout-name"].waitForExistence(timeout: 5))
    }

    // Acceptance #5 (builder capture, preset path) — set a tempo via a preset chip on
    // an exercise that has none, and the builder row chip appears; clearing it returns
    // the row to no-tempo. Operates on Overhead Press (unseeded) so the chip's
    // appearance/disappearance is unambiguous.
    func testBuilderTempoPresetShowsChipThenClears() {
        let app = launch()
        openPushEditor(app)

        let chip = app.staticTexts["exercise-tempo-Overhead Press"]
        XCTAssertFalse(chip.exists, "Overhead Press should start with no tempo")

        // Set editor → tempo picker → 3-0-1-0 preset → save.
        app.buttons["exercise-row-Overhead Press"].tap()
        let tempoRow = app.buttons["set-editor-tempo"]
        XCTAssertTrue(tempoRow.waitForExistence(timeout: 5))
        tempoRow.tap()
        let preset = app.buttons["tempo.preset.3-0-1-0"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        preset.tap()
        app.buttons["tempo.save"].tap()
        app.buttons["set-editor-done"].tap()

        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the row should show the tempo chip after saving")
        XCTAssertEqual(chip.label, "TEMPO 3·0·1·0")

        // Reopen → clear → the chip is gone.
        app.buttons["exercise-row-Overhead Press"].tap()
        app.buttons["set-editor-tempo"].tap()
        let clear = app.buttons["tempo.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        app.buttons["set-editor-done"].tap()
        XCTAssertFalse(chip.waitForExistence(timeout: 2), "clearing should remove the tempo chip")
    }

    // Acceptance #5 (builder capture, custom path) — the custom steppers drive the
    // live preview, and the saved custom value lands on the builder row chip.
    func testBuilderTempoCustomSteppersUpdatePreviewAndSave() {
        let app = launch()
        openPushEditor(app)

        app.buttons["exercise-row-Overhead Press"].tap()
        XCTAssertTrue(app.buttons["set-editor-tempo"].waitForExistence(timeout: 5))
        app.buttons["set-editor-tempo"].tap()

        // Default draft is 3-1-1-0.
        let preview = app.staticTexts["tempo.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "Preview: 3·1·1·0")

        // Increment the eccentric phase → preview updates to 4·1·1·0. (XCUITest derives
        // the stepper's child-button id from its accessibilityIdentifier.)
        let inc = app.buttons["tempo.stepper.ecc-Increment"]
        XCTAssertTrue(inc.waitForExistence(timeout: 3))
        inc.tap()
        XCTAssertEqual(preview.label, "Preview: 4·1·1·0")

        app.buttons["tempo.save"].tap()
        app.buttons["set-editor-done"].tap()

        let chip = app.staticTexts["exercise-tempo-Overhead Press"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(chip.label, "TEMPO 4·1·1·0")
    }

    // Acceptance #6 (live cue) — starting the seeded Push workout shows the prescribed
    // tempo on the first set's eyebrow. Started from the workout's detail (not Today's
    // hero) so the running workout — and thus its first exercise, Bench Press — is
    // deterministic regardless of the calendar day.
    func testLiveWorkoutShowsTempoCue() {
        let app = launch()
        openPushDetail(app)
        app.buttons["workoutDetail.start"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 5))
        app.buttons["pre.begin"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 5))

        let eyebrow = app.staticTexts["active.eyebrow"]
        XCTAssertTrue(eyebrow.waitForExistence(timeout: 5))
        XCTAssertTrue(eyebrow.label.contains("TEMPO 3·1·1·0"),
                      "live cue should show the prescribed tempo; got: \(eyebrow.label)")
    }

    // Acceptance #6 (no-tempo unchanged) — an exercise without a tempo shows no cue.
    // Jump to Overhead Press (step index 1, unseeded) and assert its eyebrow has no
    // TEMPO segment.
    func testLiveWorkoutNoTempoShowsNoCue() {
        let app = launch()
        openPushDetail(app)
        app.buttons["workoutDetail.start"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 5))
        app.buttons["pre.begin"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 5))

        app.buttons["active.chip.jump"].tap()
        let jump = app.buttons["jump.exercise.1"]
        XCTAssertTrue(jump.waitForExistence(timeout: 3))
        jump.tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["active.exerciseName"].label, "Overhead Press.")
        XCTAssertFalse(app.staticTexts["active.eyebrow"].label.contains("TEMPO"),
                       "an exercise with no tempo should show no tempo cue")
    }

    // Acceptance #7 (plan-side) — the workout detail row shows the tempo chip when set.
    func testPlanDetailShowsTempoChip() {
        let app = launch()
        openPushDetail(app)
        XCTAssertTrue(app.staticTexts["TEMPO 3·1·1·0"].waitForExistence(timeout: 5),
                      "the Bench Press row should show its prescribed tempo chip")
    }
}
