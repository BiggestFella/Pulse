import XCTest

/// Regression coverage for reordering exercises in the workout editor.
///
/// The reorder list used to be a `List` nested in the editor's `ScrollView`,
/// pinned to a `rows * rowHeight` frame with scrolling disabled — anything the
/// List laid out past that frame was clipped, and the bottom exercise vanished
/// the moment REORDER was tapped (it reappeared on DONE), so it could never be
/// moved. These tests assert every row is reachable while reordering, and that a
/// drag still reorders.
///
/// Runs against the in-memory mock world (`-uiMock`), whose seeded "Push" workout
/// has five exercises, reached through the Library so the test is date-independent.
final class WorkoutReorderUITests: XCTestCase {
    private let pushExercises = ["Bench Press", "Overhead Press", "Incline Press",
                                 "Cable Fly", "Triceps Pushdown"]

    private func launchInReorderMode() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"]
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 5))
        let push = app.buttons["workout.Push"]
        XCTAssertTrue(push.waitForExistence(timeout: 5))
        push.tap()
        XCTAssertTrue(app.staticTexts["workoutDetail.title"].waitForExistence(timeout: 5))
        app.buttons["workoutDetail.edit"].tap()
        XCTAssertTrue(app.textFields["workout-name"].waitForExistence(timeout: 5))
        let toggle = app.buttons["reorder-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        return app
    }

    /// The row element is a combined accessibility element, so query by identifier
    /// across every element type rather than guessing at `staticTexts`/`otherElements`.
    private func reorderRow(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "reorder-row-\(name)")
            .firstMatch
    }

    func testEveryExerciseStaysReachableWhileReordering() {
        let app = launchInReorderMode()
        for name in pushExercises {
            let row = reorderRow(app, name)
            XCTAssertTrue(row.waitForExistence(timeout: 5),
                          "\(name) has no reorder row")
            if !row.isHittable { app.swipeUp() }   // below the fold, not clipped
            XCTAssertTrue(row.isHittable,
                          "\(name) is not reachable in reorder mode — it can't be moved")
        }
    }

    func testDraggingTheBottomExerciseToTheTopReordersIt() {
        let app = launchInReorderMode()
        let first = reorderRow(app, pushExercises[0])
        let last = reorderRow(app, pushExercises[4])
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        if !last.isHittable { app.swipeUp() }
        let firstTop = first.frame.minY
        XCTAssertGreaterThan(last.frame.minY, firstTop, "the bottom row starts below the top row")

        // Drag by the ≡ handle (the leading edge of the row) up past the first row.
        let handle = last.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        let target = first.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.2))
        handle.press(forDuration: 0.3, thenDragTo: target)

        let movedUp = expectation(for: NSPredicate { element, _ in
            guard let row = element as? XCUIElement else { return false }
            return row.frame.minY <= firstTop
        }, evaluatedWith: last)
        wait(for: [movedUp], timeout: 5)
    }
}
