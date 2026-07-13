import XCTest
@testable import Pulse

/// Fake StatsRepository whose responses block until the test releases their
/// range, so slow/fast range switches can be interleaved deterministically
/// (BAK-222). Distinguishable payloads per range let assertions detect a
/// stale response winning.
@MainActor
private final class GatedStatsRepository: StatsRepository {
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

    /// A per-range fingerprint (also used as session count + volume).
    static func fingerprint(_ range: StatRange) -> Int {
        (StatRange.allCases.firstIndex(of: range) ?? 0) + 1
    }

    func volumeSeries(range: StatRange) async throws -> [VolumePoint] {
        await wait(for: range)
        let v = Double(Self.fingerprint(range))
        return [VolumePoint(date: Date(timeIntervalSince1970: 0), label: range.rawValue, volume: v)]
    }

    func summary(range: StatRange) async throws -> StatsSummary {
        await wait(for: range)
        return StatsSummary(sessions: Self.fingerprint(range), newPRs: 0,
                            averageDuration: 0, streak: 0)
    }

    func volumeByMuscle(range: StatRange) async throws -> [MuscleVolume] {
        await wait(for: range)
        return []
    }

    func currentStreak(asOf now: Date) async throws -> Int { 0 }
    func exerciseVolumeHistory(_ exerciseID: Exercise.ID, lastN: Int) async throws -> [VolumePoint] { [] }
    func e1rmSeries(exercise: Exercise.ID, range: StatRange) async throws -> [E1RMPoint] { [] }
}

@MainActor
final class StatsModelTests: XCTestCase {
    private func model(_ store: MockStore) -> StatsModel {
        StatsModel(repository: InMemoryStatsRepository(store: store))
    }

    func testInitialStateIsD30Loading() {
        let m = model(MockStore())
        XCTAssertEqual(m.selectedRange, .d30)
        XCTAssertEqual(m.phase, .loading)
    }

    func testLoadPopulatesLoaded() async {
        let m = model(MockStore())
        await m.load()
        XCTAssertEqual(m.phase, .loaded)
        XCTAssertEqual(m.sessions, 10)            // SampleData: 10 sessions within 30 days
        XCTAssertFalse(m.muscles.isEmpty)
        XCTAssertGreaterThan(m.totalVolume, 0)
        XCTAssertFalse(m.volumeDisplay.isEmpty)
    }

    func testSelectChangesRangeAndReloads() async {
        let m = model(MockStore())
        await m.load()
        await m.select(.d7)
        XCTAssertEqual(m.selectedRange, .d7)
        XCTAssertEqual(m.phase, .loaded)
    }

    func testMaxVolumeMuscleIsHighest() async {
        let m = model(MockStore())
        await m.load()
        let maxVol = m.muscles.map(\.volume).max()
        XCTAssertEqual(m.muscles.first { $0.id == m.maxVolumeMuscleID }?.volume, maxVol)
    }

    func testVolumeChartMaxHasFloor() async {
        let m = model(MockStore(seeded: false))
        await m.load()
        XCTAssertGreaterThanOrEqual(m.volumeChartMax, 1)   // floor — never collapses to 0
    }

    func testEmptyStoreYieldsEmptyPhase() async {
        let m = model(MockStore(seeded: false))
        await m.load()
        XCTAssertEqual(m.phase, .empty)
    }

    func testErrorThenRetryRecovers() async {
        let store = MockStore(); store.forceError = true
        let m = StatsModel(repository: InMemoryStatsRepository(store: store))
        await m.load()
        XCTAssertEqual(m.phase, .error)
        store.forceError = false
        await m.retry()
        XCTAssertEqual(m.phase, .loaded)
    }

    /// BAK-222 regression: fast consecutive range switches — the older, slower
    /// response must not overwrite the newer selection's data.
    func testStaleSlowerResponseNeverWinsOverNewerSelection() async {
        let repo = GatedStatsRepository()
        let m = StatsModel(repository: repo)
        repo.release(.all)   // ALL responds immediately; 7D stays in flight.

        // Tap 7D — its load blocks on the gated repo.
        let slowSelect = Task { await m.select(.d7) }
        // Let select(.d7) run up to its blocked fetches.
        while m.selectedRange != .d7 { await Task.yield() }
        // A few extra hops so the 7D load task's body has started and is
        // parked on the gated repository before the second tap.
        for _ in 0..<5 { await Task.yield() }

        // Tap ALL before 7D responds; this must supersede the 7D load.
        await m.select(.all)
        XCTAssertEqual(m.selectedRange, .all)
        XCTAssertEqual(m.sessions, GatedStatsRepository.fingerprint(.all))

        // Now the stale 7D response lands late…
        repo.release(.d7)
        await slowSelect.value

        // …and must not win: the screen still shows ALL data under the ALL chip.
        XCTAssertEqual(m.selectedRange, .all)
        XCTAssertEqual(m.sessions, GatedStatsRepository.fingerprint(.all))
        XCTAssertEqual(m.series.map(\.label), [StatRange.all.rawValue])
        XCTAssertEqual(m.phase, .loaded)
    }

    // Volume abbreviation moved to VolumeFormatter (single source of truth,
    // BAK-232) — see VolumeFormatterTests.

    func testTrendDerivation() {
        XCTAssertNil(StatsModel.trend(forVolumes: []))
        XCTAssertNil(StatsModel.trend(forVolumes: [100]))         // too few points
        XCTAssertEqual(StatsModel.trend(forVolumes: [50, 50, 50, 50]), 0)   // flat
        XCTAssertEqual(StatsModel.trend(forVolumes: [100, 100, 150, 150]), 50) // +50%
        XCTAssertEqual(StatsModel.trend(forVolumes: [100, 100, 80, 80]), -20) // -20%
        XCTAssertNil(StatsModel.trend(forVolumes: [0, 0, 80, 80]))           // no baseline
    }

    /// BAK-232: odd-length series split 3-vs-4 — comparing raw sums biased a
    /// flat series to "+33%"; comparing means reports 0%.
    func testTrendComparesMeansNotSumsOnOddLengthSeries() {
        XCTAssertEqual(StatsModel.trend(forVolumes: [100, 100, 100, 100, 100, 100, 100]), 0)
        XCTAssertEqual(StatsModel.trend(forVolumes: [100, 100, 100, 150, 150, 150, 150]), 50)
    }
}
