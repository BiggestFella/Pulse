import XCTest

final class ActiveWorkoutFlowTests: XCTestCase {

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"] + extraArguments   // pin to the in-memory mock world
        app.launch()
        return app
    }

    /// Start the sample workout from Today's hero and advance pre → active.
    private func startAndBegin(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["today.hero.start"].waitForExistence(timeout: 5))
        app.buttons["today.hero.start"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 5))
        app.buttons["pre.begin"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 5))
    }

    // AC1 — start hides the tab bar (takeover).
    func testStartHidesTabBar() {
        let app = launch()
        let start = app.buttons["today.hero.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.firstMatch.exists)
        start.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"),
                               evaluatedWith: app.tabBars.firstMatch)
        wait(for: [gone], timeout: 5)
    }

    // AC2 — Begin moves pre → active.
    func testBeginMovesToActive() {
        let app = launch()
        app.buttons["today.hero.start"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 5))
        app.buttons["pre.begin"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 5))
    }

    // AC17 — back from pre ends the workout, restoring the tab bar.
    func testBackFromPreReturnsToTodayWithTabBar() {
        let app = launch()
        app.buttons["today.hero.start"].tap()
        XCTAssertTrue(app.buttons["pre.back"].waitForExistence(timeout: 5))
        app.buttons["pre.back"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
    }

    // AC6 / AC12 — the Log button reads "Log set" on a normal step and
    // "Finish workout" on the final step. (Failure-set rendering — steppers + the
    // BODYWEIGHT footer, BAK-30 — is unit-covered in ActiveWorkoutModelTests; the
    // mock Start now launches the scheduled SampleData workout (BAK-57), which has
    // no failure set, so it can't be exercised through this UI path. BAK-61.)
    func testLogLabelOnNormalAndFinalStep() {
        let app = launch()
        startAndBegin(app)
        XCTAssertEqual(app.buttons["active.log"].label, "Log set")   // step 0 = warmup, non-superset

        // Drive to the end; the final set's Log button must read "Finish workout".
        var sawFinish = false
        for _ in 0..<40 {
            if app.buttons["summary.done"].exists { break }
            if app.buttons["active.log"].exists {
                if app.buttons["active.log"].label == "Finish workout" { sawFinish = true }
                app.buttons["active.log"].tap()
            } else if app.buttons["rest.skip"].exists {
                app.buttons["rest.skip"].tap()
            }
        }
        XCTAssertTrue(sawFinish, "the final set's Log button should read 'Finish workout'")
    }

    // BAK-29 — the − stepper reliably decrements (regression for the slow/
    // unresponsive minus button; the fix gives both buttons a full 44pt target).
    // Step 0 (warmup) seeds from history since BAK-185 removed the hardcoded
    // sample-weight table: the mock's LAST session's top working weight is 60 kg
    // (the older session's 62.5 must not leak in — progression reads one session).
    func testMinusStepperDecrementsWeight() {
        let app = launch()
        startAndBegin(app)
        let value = app.staticTexts["active.stepper.weight.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 3))
        XCTAssertEqual(value.label, "60 kg")
        app.buttons["active.stepper.weight.dec"].tap()
        XCTAssertEqual(value.label, "57.5 kg")
    }

    // BAK-28 — tap the value and type an exact weight (off the 2.5 boundary).
    func testManualWeightEntryUpdatesValue() {
        let app = launch()
        startAndBegin(app)
        app.staticTexts["active.stepper.weight.value"].tap()
        let field = app.textFields["active.stepper.weight.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("47.5")
        app.buttons["active.stepper.weight.done"].tap()
        XCTAssertEqual(app.staticTexts["active.stepper.weight.value"].label, "47.5 kg")
    }

    // BAK-31 — a failed save is visible and retryable; a successful retry returns
    // to the tab bar (the workout is never silently dropped).
    func testSaveFailureSurfacesErrorThenRetrySucceeds() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock", "-uiTestSaveFail"]
        app.launch()
        XCTAssertTrue(app.buttons["today.hero.start"].waitForExistence(timeout: 5))
        app.buttons["today.hero.start"].tap()
        app.buttons["pre.begin"].tap()
        for _ in 0..<30 {
            if app.buttons["summary.done"].exists { break }
            if app.buttons["active.log"].exists { app.buttons["active.log"].tap() }
            else if app.buttons["rest.skip"].exists { app.buttons["rest.skip"].tap() }
        }
        XCTAssertTrue(app.buttons["summary.done"].waitForExistence(timeout: 5))
        app.buttons["summary.done"].tap()                            // first save throws
        let retry = expectation(for: NSPredicate(format: "label == 'Retry save'"),
                                evaluatedWith: app.buttons["summary.done"])
        // Generous timeout: the save Task does file I/O (failure classification +
        // the throwing writer) and CI runners can be heavily starved, so a tight
        // wait flakes — match the 40s allowance the offline test below uses for the
        // same async-save UI update.
        wait(for: [retry], timeout: 40)
        XCTAssertTrue(app.staticTexts["summary.saveError"].exists
                      || app.otherElements["summary.saveError"].exists)
        app.buttons["summary.done"].tap()                            // retry succeeds
        // Back on Today: query a concrete element rather than the TabBar container,
        // which can be slow to re-expose after the takeover on a loaded runner.
        XCTAssertTrue(app.buttons["today.hero.start"].waitForExistence(timeout: 15))
    }

    // BAK-32 — finishing offline buffers the session on-device: the summary shows
    // the calm "saved on device" note (non-blocking), Done returns to the tab bar,
    // and the Today tab shows a persistent "pending sync" indicator.
    func testOfflineFinishBuffersAndShowsPendingSyncIndicator() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock", "-uiTestOffline"]
        app.launch()
        XCTAssertTrue(app.buttons["today.hero.start"].waitForExistence(timeout: 5))
        app.buttons["today.hero.start"].tap()
        app.buttons["pre.begin"].tap()
        for _ in 0..<30 {
            if app.buttons["summary.done"].exists { break }
            if app.buttons["active.log"].exists { app.buttons["active.log"].tap() }
            else if app.buttons["rest.skip"].exists { app.buttons["rest.skip"].tap() }
        }
        XCTAssertTrue(app.buttons["summary.done"].waitForExistence(timeout: 5))
        app.buttons["summary.done"].tap()                            // offline save → buffered
        // Calm pending-sync note appears (info, not the blocking error). Generous
        // timeout: the save Task does file I/O and CI runners can be heavily starved.
        XCTAssertTrue(app.staticTexts["summary.pendingSync"].waitForExistence(timeout: 40))
        app.buttons["summary.done"].tap()                            // Done → tear down to Today
        // The global indicator is visible after leaving the summary (a reliable
        // Button query — its presence also confirms we're back on the Today tab).
        XCTAssertTrue(app.buttons["today.pendingSync"].waitForExistence(timeout: 40))
    }

    // AC11 — swapping opens the full-catalog picker and applies the chosen
    // exercise, surfacing the SWAPPED eyebrow. Tapping "All" first browses the
    // whole catalog (not just the current muscle group), so this also covers
    // swapping for an exercise from a different muscle group. Date-independent:
    // the tapped row is always present in the mock catalog regardless of which
    // weekday-resolved workout is running (BAK-64).
    func testSwapShowsSwappedEyebrow() {
        let app = launch()
        startAndBegin(app)
        app.buttons["active.chip.swap"].tap()
        XCTAssertTrue(app.buttons["picker-filter-All"].waitForExistence(timeout: 3))
        app.buttons["picker-filter-All"].tap()                       // browse the whole catalog
        XCTAssertTrue(app.buttons["picker-row-Back Squat"].waitForExistence(timeout: 3))
        app.buttons["picker-row-Back Squat"].tap()
        app.buttons["picker-confirm"].tap()
        let swapped = expectation(for: NSPredicate(format: "label CONTAINS 'SWAPPED'"),
                                  evaluatedWith: app.staticTexts["active.eyebrow"])
        wait(for: [swapped], timeout: 3)
    }

    // AC10 — jump lands on the chosen exercise. Date-independent: the resolved mock
    // workout varies by weekday (BAK-64), so assert the exercise NAME changes (the
    // eyebrow is just the muscle group, which adjacent exercises share). The "1A"
    // superset rendering is unit-covered in ActiveWorkoutModelTests; BAK-64 tracks
    // restoring deterministic structural UI coverage via a pinned active-flow workout.
    func testJumpLandsOnExercise() {
        let app = launch()
        startAndBegin(app)
        let before = app.staticTexts["active.exerciseName"].label
        app.buttons["active.chip.jump"].tap()
        XCTAssertTrue(app.buttons["jump.exercise.2"].waitForExistence(timeout: 3))
        app.buttons["jump.exercise.2"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 3))
        XCTAssertNotEqual(app.staticTexts["active.exerciseName"].label, before)   // landed on a different exercise
    }

    // BAK-312 — a long history scrolls inside the History sheet instead of
    // overflowing it and getting clipped at both ends. The header assertions are the
    // regression guard proper: with the rows in a bare VStack, 30 of them overflowed
    // the sheet and SwiftUI clipped it symmetrically, so the "RECENT" eyebrow was
    // pushed off-screen entirely — visible, per the bug report, as a list cut off at
    // the top. Reaching the last row covers the other half (the overflow was
    // unreachable). `-uiTestLongHistory` supplies LongHistoryRepository's 30 sets.
    func testHistorySheetScrollsThroughALongHistory() {
        let app = launch(extraArguments: ["-uiTestLongHistory"])
        startAndBegin(app)
        // Swap to Back Squat first. The mock's resolved workout varies by weekday
        // (BAK-64), and on an exercise with 2+ variations the sheet's pills filter
        // history down to the selected variation — which would drop the mock's
        // variation-less sets and leave nothing to scroll. Back Squat has no
        // variations in the mock catalog, so the full 30 rows show on any day.
        app.buttons["active.chip.swap"].tap()
        XCTAssertTrue(app.buttons["picker-filter-All"].waitForExistence(timeout: 5))
        app.buttons["picker-filter-All"].tap()
        XCTAssertTrue(app.buttons["picker-row-Back Squat"].waitForExistence(timeout: 5))
        app.buttons["picker-row-Back Squat"].tap()
        app.buttons["picker-confirm"].tap()
        XCTAssertTrue(app.buttons["active.chip.history"].waitForExistence(timeout: 5))

        app.buttons["active.chip.history"].tap()

        let header = app.staticTexts["history.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(historyRow(app, "history.set.0").waitForExistence(timeout: 5),
                      "the sheet should show history rows, not the empty state")
        let earlier = app.buttons["Show earlier sessions"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 5))
        earlier.tap()
        // The bug itself: 30 rows used to push the header out of the sheet.
        XCTAssertTrue(header.isHittable, "the header should stay on screen under a long history")
        XCTAssertTrue(historyRow(app, "history.set.0").isHittable,
                      "the first row should stay on screen under a long history")
        // BAK-310 — every row carries its session's date. The mock's newest
        // session is two days ago; format mirrors `SessionDateLabel.row`. The
        // app computed its "two days ago" at launch and this test computes its
        // own now — accept the day either side so a run that straddles local
        // midnight between the two reads can't flake (the BAK-64 lesson).
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar.current
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "EEE '·' MMM d"
        let candidateDates = [-2, -3].map {
            dateFormatter.string(from: Date(timeIntervalSinceNow: Double($0) * 86_400)).uppercased()
        }
        let rowLabel = historyRow(app, "history.set.0").label
        XCTAssertTrue(candidateDates.contains { rowLabel.contains($0) },
                      "each history row shows its session's date (BAK-310); got: \(rowLabel)")

        // Walk to the last of LongHistoryRepository.setCount rows. `app.swipeUp()`
        // is the mechanism the rest of the suite uses (see CustomExerciseFlowUITests
        // .scrollTo): XCUITest won't auto-scroll a SwiftUI ScrollView, and a swipe
        // anchored on a single ~40pt row is too short to move one.
        let last = historyRow(app, "history.set.29")
        var swipes = 0
        while !last.isHittable, swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(last.isHittable, "the last row of a long history should scroll into reach")
        XCTAssertGreaterThan(swipes, 0, "30 rows should not fit at once — the test would prove nothing")
        XCTAssertTrue(header.isHittable, "the header stays pinned above the scrolling rows")
    }

    /// Queried type-agnostically: a combined accessibility element's reported type
    /// is a SwiftUI implementation detail, and the row identifier is what matters.
    private func historyRow(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    // BAK-311 — the machine chip defaults to the last-used machine, the picker
    // re-tags the slot, and History rows carry their machine tag. Swaps to
    // Back Squat first for the same reason the BAK-312 scroll test does: on an
    // exercise with 2+ variations the History sheet's pills would filter the
    // variation-less mock sets away.
    func testMachineChipPickerAndHistoryTag() {
        let app = launch()
        startAndBegin(app)
        app.buttons["active.chip.swap"].tap()
        XCTAssertTrue(app.buttons["picker-filter-All"].waitForExistence(timeout: 5))
        app.buttons["picker-filter-All"].tap()
        XCTAssertTrue(app.buttons["picker-row-Back Squat"].waitForExistence(timeout: 5))
        app.buttons["picker-row-Back Squat"].tap()
        app.buttons["picker-confirm"].tap()

        // Seeding runs off the async suggestion load, so wait on the label —
        // the mock's newest session was logged on Machine A.
        let chip = app.buttons["active.machineChip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label CONTAINS 'Machine A'"), evaluatedWith: chip)
        waitForExpectations(timeout: 5)

        // Re-tag the slot via the picker; the chip reflects it.
        chip.tap()
        XCTAssertTrue(app.buttons["machine.row.Machine B"].waitForExistence(timeout: 5))
        app.buttons["machine.row.Machine B"].tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label CONTAINS 'Machine B'"), evaluatedWith: chip)
        waitForExpectations(timeout: 5)

        // History rows show the machine their session was logged on.
        app.buttons["active.chip.history"].tap()
        let firstRow = historyRow(app, "history.set.0")
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        XCTAssertTrue(firstRow.label.contains("MACHINE A"),
                      "history row should carry its machine tag, got: \(firstRow.label)")
    }

    func testSwitchToBackupThenAddAFirstSetBaseline() {
        let app = launch()
        startAndBegin(app)
        let machine = app.buttons["active.machineChip"]
        machine.tap()
        app.buttons["machine.row.Machine B"].tap()
        XCTAssertTrue(app.staticTexts["active.loadConvention"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["active.loadConvention"].label.contains("per hand"))
        XCTAssertTrue(app.staticTexts["active.targetHistory"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["active.targetHistory"].label.contains("19 kg"))
        machine.tap()
        app.buttons["machine.add"].tap()
        let name = app.textFields["machine.addField"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Upstairs press")
        app.buttons["machine.addButton"].tap()
        XCTAssertTrue(app.staticTexts["active.firstBaseline"].waitForExistence(timeout: 5))
        XCTAssertTrue(machine.label.contains("Upstairs press"))
        XCTAssertEqual(app.staticTexts["active.stepper.weight.value"].label, "0 kg")
        app.buttons["active.log"].tap()
        XCTAssertTrue(app.buttons["rest.skip"].waitForExistence(timeout: 5))
    }

    // AC7 / AC8 — logging a non-superset set shows rest; chips adjust; skip → active.
    func testRestAppearsAndChipsAdjust() {
        let app = launch()
        startAndBegin(app)
        app.buttons["active.log"].tap()                               // log step 0 → rest
        XCTAssertTrue(app.buttons["rest.skip"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["rest.adjust.30"].exists)
        app.buttons["rest.adjust.30"].tap()
        XCTAssertTrue(app.staticTexts["rest.time"].exists)
        app.buttons["rest.skip"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 3))
    }

    // AC16 / AC17 — run to the summary; Done returns to Today with the tab bar.
    func testSummaryShowsAndDoneReturnsToTabBar() {
        let app = launch()
        startAndBegin(app)
        for _ in 0..<30 {
            if app.buttons["summary.done"].exists { break }
            if app.buttons["active.log"].exists { app.buttons["active.log"].tap() }
            else if app.buttons["rest.skip"].exists { app.buttons["rest.skip"].tap() }
        }
        XCTAssertTrue(app.buttons["summary.done"].waitForExistence(timeout: 5))
        app.buttons["summary.done"].tap()
        // Query a concrete Today element rather than the TabBar container, which
        // can be slow to re-expose after the takeover on a loaded runner.
        XCTAssertTrue(app.buttons["today.hero.start"].waitForExistence(timeout: 15))
    }

    // BAK-72 — swapping to a multi-variation exercise lets you pick the variation,
    // and the chosen variation shows on the header chip.
    func testSwapPicksVariationAndShowsItOnHeader() {
        let app = launch()
        startAndBegin(app)
        app.buttons["active.chip.swap"].tap()
        XCTAssertTrue(app.buttons["picker-filter-All"].waitForExistence(timeout: 3))
        app.buttons["picker-filter-All"].tap()             // browse the whole catalog
        XCTAssertTrue(app.buttons["picker-row-Leg Press"].waitForExistence(timeout: 3))
        app.buttons["picker-row-Leg Press"].tap()          // selects (does not confirm); variation menu appears
        let varMenu = app.buttons["picker-variation-Leg Press"]
        XCTAssertTrue(varMenu.waitForExistence(timeout: 3))
        varMenu.tap()
        app.buttons["Horizontal"].tap()                    // choose non-default variation from the menu
        app.buttons["picker-confirm"].tap()
        XCTAssertTrue(app.staticTexts["active.exerciseName"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["active.exerciseName"].label, "Leg Press.")
        XCTAssertTrue(app.buttons["active.variationChip"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["active.variationChip"].label.contains("Horizontal"))
    }

    // A single-variation exercise can be selected without committing the swap.
    func testSingleVariationSwapWaitsForConfirmation() {
        let app = launch()
        startAndBegin(app)
        let name = app.staticTexts["active.exerciseName"]
        let original = name.label
        app.buttons["active.chip.swap"].tap()
        XCTAssertTrue(app.buttons["picker-filter-All"].waitForExistence(timeout: 3))
        app.buttons["picker-filter-All"].tap()
        XCTAssertTrue(app.buttons["picker-row-Back Squat"].waitForExistence(timeout: 3))
        app.buttons["picker-row-Back Squat"].tap()
        let confirm = app.buttons["picker-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Swap for today")
        confirm.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        XCTAssertEqual(name.label, "Back Squat.")
        app.buttons["active.back"].tap()
        startAndBegin(app)
        XCTAssertEqual(name.label, original)
    }

    func testDumbbellVariationShowsLoadSetupWithoutMachineOptions() {
        continueAfterFailure = false
        let app = launch()
        startAndBegin(app)
        app.buttons["active.chip.swap"].tap()
        let all = app.buttons["picker-filter-All"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        let search = app.textFields["exercise-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Incline Chest Press")
        app.buttons["picker-row-Incline Chest Press"].tap()
        app.buttons["picker-variation-Incline Chest Press"].tap()
        app.buttons["DBs"].tap()
        app.buttons["picker-confirm"].tap()

        let load = app.buttons["active.machineChip"]
        XCTAssertTrue(load.waitForExistence(timeout: 5))
        XCTAssertEqual(load.label, "Load setup")
        load.tap()
        XCTAssertTrue(app.staticTexts["LOAD SETUP"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["load.conventionPicker"].exists)
        XCTAssertFalse(app.buttons["machine.add"].exists)
        XCTAssertFalse(app.buttons["machine.row.Machine A"].exists)
    }
}

extension ActiveWorkoutFlowTests {
    func testAdjustedLogCorrectionAndEarlyFinish() {
        let app = launch()
        startAndBegin(app)
        XCTAssertFalse(app.buttons["active.quick.1"].exists)
        XCTAssertFalse(app.switches["active.partials"].exists)
        let fewer = app.buttons["active.stepper.reps.dec"]
        if !fewer.isHittable { app.swipeUp() }
        let reps = app.staticTexts["active.stepper.reps.value"]
        let previous = Int(reps.label) ?? 0
        XCTAssertGreaterThan(previous, 0)
        fewer.tap()
        app.buttons["active.log"].tap()
        XCTAssertTrue(app.buttons["rest.edit"].waitForExistence(timeout: 5))
        app.buttons["rest.edit"].tap()
        let logged = app.buttons["loggedSet.0"]
        XCTAssertTrue(logged.label.contains("\(previous - 1) reps"))
        logged.tap()
        let field = app.textFields["correction.reps"]
        field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        field.typeText("9")
        XCTAssertEqual(field.value as? String, "9")
        app.buttons["correction.save"].tap()
        let corrected = expectation(for: NSPredicate(format: "label CONTAINS '9 reps'"),
                                    evaluatedWith: app.buttons["loggedSet.0"])
        wait(for: [corrected], timeout: 5)
        app.buttons["loggedSets.done"].tap()
        app.buttons["rest.finishEarly"].tap()
        XCTAssertTrue(app.buttons["summary.resume"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["summary.done"].exists)
        app.buttons["summary.resume"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 5))
        let original = app.staticTexts["active.exerciseName"].label
        app.buttons["active.chip.jump"].tap()
        app.buttons["jump.defer"].tap()
        XCTAssertNotEqual(app.staticTexts["active.exerciseName"].label, original)
        app.buttons["active.chip.jump"].tap()
        app.buttons["jump.add"].tap()
        let all = app.buttons["picker-filter-All"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        let movement = app.buttons["picker-row-Back Squat"]
        XCTAssertTrue(movement.waitForExistence(timeout: 5))
        movement.tap()
        app.buttons["picker-confirm"].tap()
        XCTAssertTrue(app.staticTexts["active.exerciseName"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["active.exerciseName"].label.contains("Back Squat"))
    }
}
