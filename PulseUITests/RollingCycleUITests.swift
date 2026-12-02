import XCTest

final class RollingCycleUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCreateCyclePreviewDismissStartAndChooseDifferentWorkout() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiMock", "-uiTestRollingCycle"]
        app.launch()
        let hero = app.staticTexts["today.hero.name"]
        let options = app.buttons["today.overflow"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: options)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        options.tap()
        app.buttons["Workout cycle"].tap()
        let enabled = app.switches["cycle.enabled"]
        enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(enabled.value as? String, "1")
        for workout in ["Upper A", "Lower"] {
            app.descendants(matching: .any).matching(identifier: "cycle.add").firstMatch.tap()
            app.buttons[workout].tap()
        }
        app.buttons["Save"].tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        XCTAssertEqual(hero.label, "Upper A")

        func previewLower() {
            app.buttons["today.overflow"].tap()
            app.buttons["Choose a workout for today"].tap()
            app.buttons["Lower"].tap()
            XCTAssertTrue(app.buttons["choice.confirm"].waitForExistence(timeout: 5))
        }
        previewLower()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Close"].tap()
        XCTAssertEqual(hero.label, "Upper A")
        app.buttons["today.hero.start"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 5))
        app.buttons["pre.back"].tap()
        previewLower()
        app.buttons["choice.confirm"].tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        XCTAssertEqual(hero.label, "Lower")
        app.buttons["today.hero.start"].tap()
        app.buttons["pre.begin"].tap()
        app.buttons["active.log"].tap()
        app.buttons["rest.skip"].tap()
        app.buttons["active.log"].tap()
        app.buttons["summary.done"].tap()
        assertNext("Upper A", in: app)
    }

    private func assertNext(_ name: String, in app: XCUIApplication) {
        let label = name + " is next in your cycle."
        let expected = NSPredicate(format: "label == %@", label)
        let next = XCTNSPredicateExpectation(predicate: expected, object: app.staticTexts["today.cycleReason"])
        XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 8), .completed)
    }

    func testShortenedWorkoutAdvancesOnlyWithExplicitCredit() {
        for counts in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiMock", "-uiTestRollingCycle", "-uiTestConfiguredCycle"]
            app.launch()
            let start = app.buttons["today.hero.start"]
            XCTAssertTrue(start.waitForExistence(timeout: 8))
            start.tap()
            app.buttons["pre.begin"].tap()
            app.buttons["active.log"].tap()
            app.buttons["rest.skip"].tap()
            app.buttons["active.skip"].tap()
            let toggle = app.switches["summary.countRotation"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, "0")
            if counts { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
            app.buttons["summary.done"].tap()
            assertNext(counts ? "Lower" : "Upper A", in: app)
            app.terminate()
        }
    }

}
