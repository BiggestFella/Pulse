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
        XCTAssertTrue(app.buttons["Today only"].waitForExistence(timeout: 5))
        let usual = app.buttons["Make this my usual"]
        XCTAssertTrue(usual.exists)
        usual.tap()
        XCTAssertTrue(usual.isSelected)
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
