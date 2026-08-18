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
        let firstRow = reorderRow(app, pushExercises[0])
        let lastRow = reorderRow(app, pushExercises[4])
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        XCTAssertTrue(lastRow.waitForExistence(timeout: 5))
        if !lastRow.isHittable { app.swipeUp() }
        XCTAssertGreaterThan(lastRow.frame.minY, firstRow.frame.minY,
                             "the bottom row should start below the top row")

        // Reordering is a drag on the row's ≡ handle (a separate element from the
        // row label, so a drag elsewhere still scrolls the editor). Slow velocity
        // and a hold at the end give SwiftUI intermediate touches to track and time
        // to settle before the finger lifts.
        let handle = app.descendants(matching: .any)
            .matching(identifier: "reorder-handle-\(pushExercises[4])")
            .firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "the bottom row has no drag handle")
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.3,
                   thenDragTo: firstRow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow,
                   thenHoldForDuration: 0.3)

        let movedAboveTheFirstRow = expectation(for: NSPredicate { element, _ in
            guard let dragged = element as? XCUIElement else { return false }
            return dragged.frame.minY < firstRow.frame.minY
        }, evaluatedWith: lastRow)
        wait(for: [movedAboveTheFirstRow], timeout: 5)
    }
}
