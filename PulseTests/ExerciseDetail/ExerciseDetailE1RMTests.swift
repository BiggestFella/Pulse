import XCTest
@testable import Pulse

/// e1RM-trend behavior of `ExerciseDetailModel` (BAK-240): series loading,
/// range switching (BAK-222 supersede pattern), delta math and PR marking.
@MainActor
final class ExerciseDetailE1RMTests: XCTestCase {

    // MARK: - Fixtures

    /// Bench Press over the seeded store: 4 push sessions (~22/15/8/1 days ago)
    /// at 60/62.5/65/70 kg — strictly rising e1RM, all within 30 days.
    private func makeModel(statsRepo: (any StatsRepository)? = nil) -> ExerciseDetailModel {
        let store = MockStore()
        let bench = store.exercises.first { $0.name == "Bench Press" }!
        return ExerciseDetailModel(
            exerciseID: bench.id,
            exerciseRepo: InMemoryExerciseRepository(store: store),
            sessionRepo: InMemorySessionRepository(store: store),
            prRepo: InMemoryPRRepository(store: store),
            statsRepo: statsRepo ?? InMemoryStatsRepository(store: store))
    }

    // MARK: - Loading & range switching

    func testLoadPopulatesSeriesForDefaultRange() async {
        let m = makeModel()
        await m.load()
        XCTAssertEqual(m.e1rmRange, .defaultRange)
        XCTAssertEqual(m.e1rmSeries.count, 4)
        XCTAssertEqual(m.e1rmSeries.map(\.date), m.e1rmSeries.map(\.date).sorted(),
                       "oldest → newest")
        XCTAssertTrue(m.showsE1RMChart)
    }

    func testSelectRangeRefetchesSeries() async {
        let m = makeModel()
        await m.load()
        await m.selectE1RMRange(.d7)
        XCTAssertEqual(m.e1rmRange, .d7)
        XCTAssertEqual(m.e1rmSeries.count, 1, "only the ~1-day-ago session is within 7 days")
        XCTAssertFalse(m.showsE1RMChart, "a trend needs two points")
        XCTAssertNil(m.e1rmDeltaText)
    }

    func testSelectSameRangeIsNoOp() async {
        let m = makeModel()
        await m.load()
        let before = m.e1rmSeries
        await m.selectE1RMRange(.defaultRange)
        XCTAssertEqual(m.e1rmSeries, before)
    }

    /// A stats-repo failure empties the trend section but must not take down
    /// the rest of the screen (sessions/PB load independently).
    func testSeriesFailureKeepsScreenLoaded() async {
        let m = makeModel(statsRepo: ThrowingStatsRepository())
        await m.load()
        guard case .loaded = m.phase else { return XCTFail("expected .loaded, got \(m.phase)") }
        XCTAssertTrue(m.e1rmSeries.isEmpty)
        XCTAssertFalse(m.showsE1RMChart)
    }

    /// BAK-222 pattern: a slower, superseded range response must never
    /// overwrite the newer selection's series.
    func testStaleSlowerRangeResponseNeverWins() async {
        let repo = GatedE1RMStatsRepository()
        let m = makeModel(statsRepo: repo)
        repo.release(.defaultRange)   // let the initial load complete
        await m.load()
        XCTAssertEqual(m.e1rmSeries.count, GatedE1RMStatsRepository.pointCount(.defaultRange))

        repo.release(.all)            // ALL responds immediately; 7D stays in flight
        let slowSelect = Task { await m.selectE1RMRange(.d7) }
        while m.e1rmRange != .d7 { await Task.yield() }
        for _ in 0..<5 { await Task.yield() }   // let the 7D fetch park on the gate

        await m.selectE1RMRange(.all)
        XCTAssertEqual(m.e1rmRange, .all)
        XCTAssertEqual(m.e1rmSeries.map(\.label),
                       Array(repeating: StatRange.all.rawValue,
                             count: GatedE1RMStatsRepository.pointCount(.all)))

        repo.release(.d7)             // the stale 7D response lands late…
        await slowSelect.value
        // …and must not win: the section still shows ALL data under the ALL chip.
        XCTAssertEqual(m.e1rmRange, .all)
        XCTAssertEqual(m.e1rmSeries.first?.label, StatRange.all.rawValue)
    }

    // MARK: - Derived display

    func testChartFractionsNormalizedWithPeakAtOne() async {
        let m = makeModel()
        await m.load()
        XCTAssertEqual(m.e1rmChartFractions.count, 4)
        XCTAssertEqual(m.e1rmChartFractions.last, 1.0, "rising series peaks at the latest bar")
        XCTAssertTrue(m.e1rmChartFractions.allSatisfy { $0 > 0 && $0 <= 1 })
    }

    func testLatestE1RMAndDeltaTextMatchSeries() async {
        let m = makeModel()
        await m.load()
        // Best counting set each session is the 8-rep one → Epley(weight, 8).
        XCTAssertEqual(m.latestE1RM ?? 0, epley1RM(weight: 70, reps: 8), accuracy: 0.0001)
        // 76 kg → 88.67 kg ⇒ +16.67% ⇒ rounds to 17.
        let month = SessionDateLabel.month(m.e1rmSeries.first!.date)
        XCTAssertEqual(m.e1rmDeltaText, "UP 17% SINCE \(month)")
    }

    func testPRIndicesOnRisingSeriesMarkAllButBaseline() async {
        let m = makeModel()
        await m.load()
        XCTAssertEqual(m.e1rmPRIndices, [1, 2, 3])
    }

    // MARK: - Pure math

    func testDeltaMath() {
        XCTAssertEqual(ExerciseDetailModel.delta(first: 100, last: 112), 12)
        XCTAssertEqual(ExerciseDetailModel.delta(first: 100, last: 90), -10)
        XCTAssertEqual(ExerciseDetailModel.delta(first: 76, last: 88.6667), 17)  // rounds
        XCTAssertEqual(ExerciseDetailModel.delta(first: 50, last: 50), 0)
        XCTAssertNil(ExerciseDetailModel.delta(first: 0, last: 80), "no baseline")
    }

    func testPRIndicesMath() {
        XCTAssertEqual(ExerciseDetailModel.prIndices(forE1RMs: []), [])
        XCTAssertEqual(ExerciseDetailModel.prIndices(forE1RMs: [100]), [])
        XCTAssertEqual(ExerciseDetailModel.prIndices(forE1RMs: [100, 100, 100]), [],
                       "a plateau sets no PR")
        XCTAssertEqual(ExerciseDetailModel.prIndices(forE1RMs: [100, 105, 105, 110, 108]),
                       [1, 3], "strict running max; baseline and dips unmarked")
        XCTAssertEqual(ExerciseDetailModel.prIndices(forE1RMs: [110, 100, 90]), [],
                       "declining series has no PRs")
        XCTAssertEqual(ExerciseDetailModel.prIndices(forE1RMs: [100, 90, 101]), [2],
                       "recovery counts only once it beats the old max")
    }
}

// MARK: - Test doubles

/// Every call fails — isolates a stats-repo outage from the other repos.
private struct ThrowingStatsRepository: StatsRepository {
    func volumeSeries(range: StatRange) async throws -> [VolumePoint] { throw RepositoryError.forced }
    func summary(range: StatRange) async throws -> StatsSummary { throw RepositoryError.forced }
    func volumeByMuscle(range: StatRange) async throws -> [MuscleVolume] { throw RepositoryError.forced }
    func currentStreak(asOf now: Date) async throws -> Int { throw RepositoryError.forced }
    func exerciseVolumeHistory(_ exerciseID: Exercise.ID, lastN: Int) async throws -> [VolumePoint] { throw RepositoryError.forced }
    func e1rmSeries(exercise: Exercise.ID, range: StatRange) async throws -> [E1RMPoint] { throw RepositoryError.forced }
}

/// Gated fake mirroring `StatsModelTests.GatedStatsRepository` (BAK-222):
/// `e1rmSeries` blocks until its range is released, and returns a per-range
/// fingerprint (point count + label) so a stale response winning is detectable.
@MainActor
private final class GatedE1RMStatsRepository: StatsRepository {
    private var released: Set<StatRange> = []
    private var waiters: [StatRange: [CheckedContinuation<Void, Never>]] = [:]

    func release(_ range: StatRange) {
        released.insert(range)
        waiters[range, default: []].forEach { $0.resume() }
        waiters[range] = []
    }

    private func wait(for range: StatRange) async {
        guard !released.contains(range) else { return }
        await withCheckedContinuation { waiters[range, default: []].append($0) }
    }

    static func pointCount(_ range: StatRange) -> Int {
        (StatRange.allCases.firstIndex(of: range) ?? 0) + 1
    }

    func e1rmSeries(exercise: Exercise.ID, range: StatRange) async throws -> [E1RMPoint] {
        await wait(for: range)
        return (0..<Self.pointCount(range)).map { i in
            E1RMPoint(sessionID: UUID(),
                      date: Date(timeIntervalSince1970: Double(i) * 86_400),
                      label: range.rawValue,
                      e1rm: 100 + Double(i))
        }
    }

    // Unused by ExerciseDetailModel.
    func volumeSeries(range: StatRange) async throws -> [VolumePoint] { [] }
    func summary(range: StatRange) async throws -> StatsSummary {
        StatsSummary(sessions: 0, newPRs: 0, averageDuration: 0, streak: 0)
    }
    func volumeByMuscle(range: StatRange) async throws -> [MuscleVolume] { [] }
    func currentStreak(asOf now: Date) async throws -> Int { 0 }
    func exerciseVolumeHistory(_ exerciseID: Exercise.ID, lastN: Int) async throws -> [VolumePoint] { [] }
}
