import XCTest

final class WorkoutFlexibilityUITests: XCTestCase {
    func testPreviewingCoverageSwitchLeavesUpperPlannedUntilAcceptance() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiMock", "-uiTestRollingCycle", "-uiTestConfiguredCycle", "-uiTestCoveragePreview"]
        app.launch()
        let hero = app.staticTexts["today.hero.name"]
        XCTAssertTrue(hero.waitForExistence(timeout: 8))
        XCTAssertEqual(hero.label, "Upper A")
        let option = app.buttons["coverage.option.switchWorkout"]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        if !option.isHittable { app.swipeUp() }
        option.tap()
        let cancel = app.buttons["coverage.cancelPreview"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        XCTAssertEqual(hero.label, "Upper A")
        option.tap()
        app.buttons["coverage.accept"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Lower."].exists)
        app.buttons["pre.back"].tap()
        XCTAssertTrue(app.buttons["coverage.open"].waitForExistence(timeout: 5))
        XCTAssertFalse(option.exists)
    }

    func testTemporaryAndLastingSwapChoicesAreAvailableWhileTraining() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiMock"]
        app.launch()
        let start = app.buttons["today.hero.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        app.buttons["pre.begin"].tap()
        let swap = app.buttons["active.chip.swap"]
        XCTAssertTrue(swap.waitForExistence(timeout: 5))
        swap.tap()
        let all = app.buttons["picker-filter-All"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        let replacement = app.buttons["picker-row-Leg Press"]
        XCTAssertTrue(replacement.waitForExistence(timeout: 5))
        replacement.tap()
        let variation = app.buttons["picker-variation-Leg Press"]
        variation.tap()
        app.buttons["Horizontal"].tap()
        let temporary = app.buttons["picker-confirm"]
        XCTAssertTrue(temporary.exists)
        XCTAssertEqual(temporary.label, "Swap for today")
        let usual = app.buttons["picker-update-workout"]
        XCTAssertTrue(usual.exists)
        XCTAssertEqual(usual.label, "Update saved workout")
        temporary.tap()
        let name = app.staticTexts["active.exerciseName"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.label, "Leg Press.")

        swap.tap()
        XCTAssertTrue(variation.waitForExistence(timeout: 5))
        XCTAssertFalse(usual.exists)
        variation.tap()
        app.buttons["Horizontal"].tap()
        XCTAssertTrue(usual.waitForExistence(timeout: 5))
        usual.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        app.buttons["active.back"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        app.buttons["pre.begin"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.label, "Leg Press.")
        XCTAssertTrue(app.buttons["active.variationChip"].label.contains("Horizontal"))
    }

    func testCoverageTrialStartsWithPlannedWorkoutAndShowsCountingRules() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiMock"]
        app.launch()
        XCTAssertTrue(app.buttons["today.hero.start"].waitForExistence(timeout: 10))
        let settings = app.buttons["coverage.open"]
        if !settings.isHittable { app.swipeUp() }
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.staticTexts["coverage.rules"].waitForExistence(timeout: 5))
    }
}
