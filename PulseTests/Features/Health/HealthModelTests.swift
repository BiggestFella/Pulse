import XCTest
@testable import Pulse

@MainActor
final class HealthModelTests: XCTestCase {

    func testUnavailableWhenHealthMissing() async {
        let model = HealthModel(health: MockHealthService(available: false, state: .unavailable))
        await model.load()
        XCTAssertEqual(model.phase, .unavailable)
    }

    func testNeedsAuthWhenNotDetermined() async {
        let model = HealthModel(health: MockHealthService(state: .notDetermined))
        await model.load()
        XCTAssertEqual(model.phase, .needsAuth)
    }

    func testLoadsStepsAndWeightWhenAuthorized() async {
        let svc = MockHealthService(state: .authorized,
                                    stepsByDay: MockHealthService.sampleSteps(),
                                    weights: MockHealthService.sampleWeights())
        let model = HealthModel(health: svc)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.stepDays.count, 7)
        XCTAssertTrue(model.hasSteps)
        XCTAssertTrue(model.hasWeight)
        XCTAssertNotNil(model.latestWeight)
    }

    func testConnectRequestsAuthorizationThenLoads() async {
        let svc = MockHealthService(state: .notDetermined)
        let model = HealthModel(health: svc)
        await model.load()
        XCTAssertEqual(model.phase, .needsAuth)

        await model.connect()
        XCTAssertTrue(svc.didRequestAuthorization)
        XCTAssertEqual(model.phase, .loaded)
    }

    func testConnectWithDeclinedSharingLoadsEmpty() async {
        // The user declines at the permission sheet. Real HealthKit never reports a
        // read denial — the prompt just "completes" — so connect() proceeds to load
        // and reads come back empty. We surface an honest empty `.loaded` state (the
        // section hints guide the user) rather than pretending we detected the decline.
        let svc = MockHealthService(state: .notDetermined)
        svc.grantsOnRequest = false
        let model = HealthModel(health: svc)
        await model.connect()
        XCTAssertTrue(svc.didRequestAuthorization)
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertFalse(model.hasSteps)
        XCTAssertFalse(model.hasWeight)
    }

    func testErrorWhenReadsThrow() async {
        let svc = MockHealthService(state: .authorized)
        svc.readError = URLError(.badServerResponse)
        let model = HealthModel(health: svc)
        await model.load()
        XCTAssertEqual(model.phase, .error)
    }

    func testStepChartMaxScalesToLargestDay() async {
        let svc = MockHealthService(state: .authorized,
            stepsByDay: [DaySteps(date: Date(timeIntervalSince1970: 0), steps: 5000),
                         DaySteps(date: Date(timeIntervalSince1970: 86_400), steps: 10_000)])
        let model = HealthModel(health: svc)
        await model.load()
        XCTAssertEqual(model.stepChartMax, 10_000)
        XCTAssertEqual(model.stepBarFraction(model.stepDays[0]), 0.5, accuracy: 0.0001)
        XCTAssertEqual(model.stepBarFraction(model.stepDays[1]), 1.0, accuracy: 0.0001)
    }

    func testWorkoutSyncToggleWritesPreference() {
        HealthSyncPreference.isWorkoutSyncEnabled = false
        let model = HealthModel(health: MockHealthService())
        XCTAssertFalse(model.workoutSyncEnabled)

        model.workoutSyncEnabled = true
        XCTAssertTrue(HealthSyncPreference.isWorkoutSyncEnabled)

        HealthSyncPreference.isWorkoutSyncEnabled = false   // cleanup shared default
    }
}
