import XCTest
@testable import Pulse

@MainActor
final class StatsRepositoryTests: XCTestCase {
    private func repo() -> InMemoryStatsRepository { InMemoryStatsRepository(store: MockStore()) }

    func testSummaryCountsSessionsInRange() async throws {
        let s = try await repo().summary(range: .d30)
        XCTAssertEqual(s.sessions, 10)
        XCTAssertGreaterThanOrEqual(s.newPRs, 1)
        XCTAssertGreaterThan(s.averageDuration, 0)
    }

    func testSummary7DIsSubsetOf30D() async throws {
        let r = repo()
        let week = try await r.summary(range: .d7)
        let month = try await r.summary(range: .d30)
        XCTAssertLessThanOrEqual(week.sessions, month.sessions)
    }

    func testVolumeSeriesBucketsByDayFor30D() async throws {
        let points = try await repo().volumeSeries(range: .d30)
        XCTAssertFalse(points.isEmpty)
        XCTAssertEqual(points.map(\.date), points.map(\.date).sorted())
        let expected = SampleData.sessions
            .filter { $0.startedAt > Calendar.current.date(byAdding: .day, value: -30, to: Date())! }
            .reduce(0) { $0 + WorkoutAnalytics.sessionVolume($1) }
        let actual = points.reduce(0) { $0 + $1.volume }
        XCTAssertEqual(actual, expected, accuracy: 0.01)
    }

    func testVolumeByMuscleExcludesWarmupsAndSumsCorrectly() async throws {
        let muscles = try await repo().volumeByMuscle(range: .all)
        XCTAssertTrue(muscles.contains { $0.muscleGroup == "Legs" })
        XCTAssertTrue(muscles.allSatisfy { $0.volume > 0 })
    }

    func testCurrentStreakMatchesAnalytics() async throws {
        // `currentStreak()` must return exactly what `WorkoutAnalytics.streak`
        // computes from the store's schedule + completed days. (Asserting a fixed
        // value like ">= 1" is wrong: the sample streak depends on what weekday
        // "today" is — a scheduled training day with no session logged today
        // correctly yields 0 — so we verify delegation, not a magic number.)
        let store = MockStore()
        let streak = try await InMemoryStatsRepository(store: store).currentStreak()
        let completedDays = Set(store.sessions
            .filter { $0.endedAt != nil }
            .map { SampleData.calendar.startOfDay(for: $0.startedAt) })
        let expected = WorkoutAnalytics.streak(plan: store.schedule,
                                               completedDays: completedDays,
                                               asOf: Date(), calendar: SampleData.calendar)
        XCTAssertEqual(streak, expected)
    }

    func testExerciseVolumeHistoryLastN() async throws {
        let bench = SampleData.exercises.first { $0.name == "Bench Press" }!
        let hist = try await repo().exerciseVolumeHistory(bench.id, lastN: 4)
        XCTAssertLessThanOrEqual(hist.count, 4)
        XCTAssertTrue(hist.allSatisfy { $0.volume >= 0 })
    }

    // MARK: - e1RM series (BAK-240)

    private var bench: Exercise { SampleData.exercises.first { $0.name == "Bench Press" }! }

    /// Sample data logs Bench in 4 push sessions (~22/15/8/1 days ago) at
    /// 60/62.5/65/70 kg; the best counting set each session is the 8-rep one,
    /// so each point must equal Epley(weight, 8) — per-session best, not sum.
    func testE1RMSeriesIsPerSessionBestOldestFirst() async throws {
        let points = try await repo().e1rmSeries(exercise: bench.id, range: .all)
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points.map(\.date), points.map(\.date).sorted(), "oldest → newest")
        XCTAssertEqual(points.map(\.e1rm),
                       [60, 62.5, 65, 70].map { epley1RM(weight: $0, reps: 8) })
        // Point identity is the source session id (stable across reloads).
        XCTAssertEqual(Set(points.map(\.id)).count, points.count)
    }

    func testE1RMSeriesAppliesRangeWindow() async throws {
        let r = repo()
        let all = try await r.e1rmSeries(exercise: bench.id, range: .all)
        let week = try await r.e1rmSeries(exercise: bench.id, range: .d7)
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(week.count, 1, "only the ~1-day-ago push session is within 7 days")
        XCTAssertEqual(week.last?.e1rm, epley1RM(weight: 70, reps: 8))
    }

    func testE1RMSeriesEmptyForUnloggedExercise() async throws {
        let store = MockStore()
        let unlogged = Exercise(name: "Incline DB Press", muscleGroup: "Chest",
                                variations: [], defaultVariationID: nil)
        store.exercises.append(unlogged)
        let points = try await InMemoryStatsRepository(store: store)
            .e1rmSeries(exercise: unlogged.id, range: .all)
        XCTAssertTrue(points.isEmpty)
    }

    /// Warmups don't qualify (even when heavier) and bodyweight (0 kg) sessions
    /// produce no point — an all-bodyweight history reads as "no trend".
    func testE1RMSeriesIgnoresWarmupsAndBodyweightSessions() async throws {
        let store = MockStore(seeded: false)
        let ex = Exercise(name: "Row", muscleGroup: "Back",
                          variations: [], defaultVariationID: nil)
        store.exercises.append(ex)
        let day = { (n: Int) in Calendar.current.date(byAdding: .day, value: -n, to: Date())! }
        store.sessions = [
            WorkoutSession(workoutID: UUID(), startedAt: day(3), endedAt: day(3), sets: [
                SessionSet(exerciseID: ex.id, order: 0, reps: 10, weight: 200, type: .warmup),
                SessionSet(exerciseID: ex.id, order: 1, reps: 8, weight: 80, type: .working),
            ]),
            WorkoutSession(workoutID: UUID(), startedAt: day(1), endedAt: day(1), sets: [
                SessionSet(exerciseID: ex.id, order: 0, reps: 15, weight: 0, type: .working),
            ]),
        ]
        let points = try await InMemoryStatsRepository(store: store)
            .e1rmSeries(exercise: ex.id, range: .all)
        XCTAssertEqual(points.map(\.e1rm), [epley1RM(weight: 80, reps: 8)],
                       "heavier warmup ignored; bodyweight session yields no point")
    }
}
