import XCTest
@testable import Pulse

@MainActor
final class HealthExportingSessionWriterTests: XCTestCase {
    private func session(ended: Bool = true) -> WorkoutSession {
        WorkoutSession(workoutID: UUID(),
                       startedAt: Date(timeIntervalSince1970: 1_000),
                       endedAt: ended ? Date(timeIntervalSince1970: 4_600) : nil,
                       sets: [])
    }

    func testExportsAfterSuccessfulSaveWhenEnabled() async throws {
        let inner = MockSessionWriter()
        let health = MockHealthService()
        let w = HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { true })
        try await w.save(session())
        XCTAssertEqual(inner.saved.count, 1)
        XCTAssertEqual(health.savedWorkouts.count, 1)
        XCTAssertEqual(health.savedWorkouts.first?.start, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(health.savedWorkouts.first?.end, Date(timeIntervalSince1970: 4_600))
    }

    func testSkipsExportWhenDisabled() async throws {
        let inner = MockSessionWriter()
        let health = MockHealthService()
        let w = HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { false })
        try await w.save(session())
        XCTAssertEqual(inner.saved.count, 1)
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }

    func testDoesNotExportWhenCanonicalSaveFails() async {
        let inner = MockSessionWriter(); inner.failAlways = URLError(.notConnectedToInternet)
        let health = MockHealthService()
        let w = HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { true })
        do { try await w.save(session()); XCTFail("expected the inner failure to propagate") }
        catch { /* expected */ }
        XCTAssertTrue(health.savedWorkouts.isEmpty)   // canonical save must win first
    }

    func testSkipsExportWhenSessionHasNoEnd() async throws {
        let inner = MockSessionWriter()
        let health = MockHealthService()
        let w = HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { true })
        try await w.save(session(ended: false))
        XCTAssertEqual(inner.saved.count, 1)
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }

    func testSkipsExportWhenHealthUnavailable() async throws {
        let inner = MockSessionWriter()
        let health = MockHealthService(available: false, state: .unavailable)
        let w = HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { true })
        try await w.save(session())
        XCTAssertEqual(inner.saved.count, 1)
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }

    func testExportFailureIsSwallowed() async throws {
        let inner = MockSessionWriter()
        let health = MockHealthService(); health.saveError = URLError(.badURL)
        let w = HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { true })
        try await w.save(session())   // must not throw despite the export failing
        XCTAssertEqual(inner.saved.count, 1)
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }
}
