import XCTest

final class WorkoutFlexibilityUITests: XCTestCase {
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
