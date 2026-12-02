import XCTest
@testable import Pulse

@MainActor
final class CoverageTrialModelTests: XCTestCase {
    func testBufferedSetsCountOnceAndAConfirmedCorrectionWins() async {
        let store = MockStore(seeded: false)
        let curl = Exercise(name: "Leg Curl", muscleGroup: "Legs", variations: [])
        let crunch = Exercise(name: "Crunch", muscleGroup: "Other", variations: [])
        store.exercises = [curl, crunch]
        let sets = (0..<3).map { SessionSet(exerciseID: curl.id, order: $0, reps: 8, weight: 30, type: .working) }
        let pending = WorkoutSession(workoutID: UUID(), startedAt: .now, endedAt: .now, sets: sets)
        var confirmed = pending
        confirmed.sets = [sets[0]]
        confirmed.sets[0].exerciseID = crunch.id
        store.sessions = [confirmed]
        let model = CoverageTrialModel(preferences: InMemoryCoverageRepository(), sessions: InMemorySessionRepository(store: store),
                                      catalog: InMemoryExerciseRepository(store: store), bufferedSessions: { [pending] })
        await model.load(details: true)
        XCTAssertEqual(model.counts[.hamstrings]?.sets, 2)
        XCTAssertEqual(model.counts[.abs]?.sets, 1)
    }

    func testSavingTrialResponsesKeepsOriginalPlanAndRecordsItsEvidence() async throws {
        let store = MockStore(seeded: false)
        let exercise = Exercise(name: "Leg Curl", muscleGroup: "Legs", variations: [])
        store.exercises = [exercise]
        let date = Calendar.current.date(byAdding: .day, value: -4, to: .now)!
        store.sessions = [WorkoutSession(workoutID: UUID(), startedAt: date, endedAt: date,
            sets: [SessionSet(exerciseID: exercise.id, order: 0, reps: 8, weight: 30, type: .working)])]
        let preferences = InMemoryCoverageRepository()
        let model = CoverageTrialModel(preferences: preferences, sessions: InMemorySessionRepository(store: store),
                                      catalog: InMemoryExerciseRepository(store: store))
        await model.load(details: true)
        var settings = model.settings
        settings.targets[TrainingMuscle.hamstrings.rawValue] = 8
        settings.mode = .recency
        let saved = await model.save(settings)
        XCTAssertTrue(saved)
        XCTAssertEqual(model.candidate, .hamstrings)
        let upper = UUID()
        let recorded = await model.respond(.dismissed, action: "Keep Upper A", reason: "Limited time", workout: upper)
        XCTAssertTrue(recorded)
        let response = try XCTUnwrap(model.responses.first)
        XCTAssertEqual(response.planned, upper)
        XCTAssertEqual(response.decision, .dismissed)
        XCTAssertEqual(response.reason, "Limited time")
        XCTAssertEqual(response.sets, 1)
        XCTAssertEqual(response.target, 8)
        XCTAssertEqual(response.lastTrained, date)
        XCTAssertTrue(model.hasResponseToday(for: upper))
        let relaunched = CoverageTrialModel(preferences: preferences, sessions: InMemorySessionRepository(store: store),
                                           catalog: InMemoryExerciseRepository(store: store))
        await relaunched.load()
        XCTAssertTrue(relaunched.hasResponseToday(for: upper))
        XCTAssertEqual(relaunched.settings.mode, .recency)
    }
}
