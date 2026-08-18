import XCTest

/// Regression coverage for reordering exercises in the workout editor.
///
/// The reorder list used to be a `List` nested in the editor's `ScrollView`,
/// pinned to a `rows * rowHeight` frame with scrolling disabled — anything the
/// List laid out past that frame was clipped, and the bottom exercise vanished
/// the moment REORDER was tapped (it reappeared on DONE), so it could never be
/// moved. These tests assert every row is reachable while reordering, and that
/// the order can actually be changed from there.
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

    func testMovingTheBottomExerciseUpReordersIt() {
        let app = launchInReorderMode()
        let firstRow = reorderRow(app, pushExercises[0])
        let lastRow = reorderRow(app, pushExercises[4])
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        XCTAssertTrue(lastRow.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(lastRow.frame.minY, firstRow.frame.minY,
                             "the bottom row should start below the top row")

        // Step it to the top. (The ≡ handle drags too, but a synthesized drag does
        // not reliably drive a SwiftUI gesture nested in a ScrollView, so the
        // assertion rides on the buttons — the affordance that must always work.)
        let up = app.buttons["reorder-up-\(pushExercises[4])"]
        XCTAssertTrue(up.waitForExistence(timeout: 5), "the bottom row has no move-up button")
        for _ in 0..<4 {
            if !up.isHittable { app.swipeUp() }
            up.tap()
        }

        XCTAssertLessThan(lastRow.frame.minY, firstRow.frame.minY,
                          "the bottom exercise should now sit above the one that was first")
        XCTAssertFalse(app.buttons["reorder-up-\(pushExercises[4])"].isEnabled,
                       "move up should be disabled once a row is first")
    }
}
