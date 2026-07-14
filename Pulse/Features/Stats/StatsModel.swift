import Foundation
import Observation

/// Read-only Stats screen model. Composes the screen from the merged BAK-6
/// `StatsRepository` (summary + volume series + volume-by-muscle) and derives the
/// display strings the design needs (abbreviated volume, trend, bar scaling).
@MainActor
@Observable
final class StatsModel {
    enum Phase: Equatable { case loading, loaded, empty, error }

    private(set) var phase: Phase = .loading
    private(set) var selectedRange: StatRange = .defaultRange

    private(set) var series: [VolumePoint] = []
    private(set) var base: StatsSummary?            // sessions / newPRs / avgDuration / streak
    private(set) var muscles: [MuscleVolume] = []

    /// Display unit (BAK-239) — set by `StatsView` from the app-wide preference.
    /// Volume math stays kg; only `volumeDisplay`/`unitsLabel` convert.
    var units: Units = .kg

    /// Hero eyebrow unit token ("KG"/"LB").
    var unitsLabel: String { units.suffix.uppercased() }

    private let repository: any StatsRepository

    /// Most recent in-flight load, so a newer range selection supersedes an
    /// older one and a slow stale response can never win (BAK-222). Same
    /// pattern as `TodayModel.load()`.
    private var inFlightLoad: Task<Void, Never>?

    init(repository: any StatsRepository) { self.repository = repository }

    // MARK: - loading

    func load() async {
        inFlightLoad?.cancel()
        let task = Task { @MainActor in
            phase = .loading
            do {
                // The three range queries are independent — fan out (BAK-213).
                async let summaryFetch = repository.summary(range: selectedRange)
                async let seriesFetch = repository.volumeSeries(range: selectedRange)
                async let musclesFetch = repository.volumeByMuscle(range: selectedRange)
                let (summary, series, muscles) = try await (summaryFetch, seriesFetch, musclesFetch)
                try Task.checkCancellation()   // superseded? leave state to the newer load
                self.base = summary
                self.series = series
                self.muscles = muscles
                phase = (series.isEmpty && summary.sessions == 0) ? .empty : .loaded
            } catch is CancellationError {
                // A newer load took over; don't clobber its state.
            } catch {
                // A superseded load's failure must not clobber the newer load either.
                guard !Task.isCancelled else { return }
                phase = .error
            }
        }
        inFlightLoad = task
        await task.value
    }

    func select(_ range: StatRange) async {
        guard range != selectedRange else { return }
        selectedRange = range
        await load()
    }

    func retry() async { await load() }

    // MARK: - derived display

    var totalVolume: Double { series.reduce(0) { $0 + $1.volume } }
    var volumeDisplay: String { VolumeFormatter.abbreviatedUpper(totalVolume, unit: units) }
    var chartValues: [Double] { series.map(\.volume) }

    /// Max for bar scaling, with a floor so a lone non-zero bar never collapses.
    var volumeChartMax: Double { max(chartValues.max() ?? 0, 1) }

    /// Trend vs the earlier half of the window (derived from the series — the
    /// merged repo exposes no prior-period query). `nil` when there's too little
    /// data to compare (renders "—").
    var trendPct: Int? { Self.trend(forVolumes: chartValues) }

    /// Pure, testable trend: % change of the later half vs the earlier half.
    /// Compares per-point *means*, not raw sums — an odd-length series splits
    /// 3-vs-4 and comparing sums biased a flat series upward by ~a third (BAK-232).
    static func trend(forVolumes v: [Double]) -> Int? {
        guard v.count >= 2 else { return nil }
        let mid = v.count / 2
        let earlier = v[..<mid]
        let later = v[mid...]
        let earlierMean = earlier.reduce(0, +) / Double(earlier.count)
        let laterMean = later.reduce(0, +) / Double(later.count)
        guard earlierMean > 0 else { return nil }
        return Int((((laterMean - earlierMean) / earlierMean) * 100).rounded())
    }

    var sessions: Int { base?.sessions ?? 0 }
    var newPRs: Int { base?.newPRs ?? 0 }
    var avgTimeMinutes: Int { Int((base?.averageDuration ?? 0) / 60) }
    var streakDays: Int { base?.streak ?? 0 }

    /// The single highest-volume muscle row (gets the `accent2` bar). The repo
    /// returns muscles volume-descending, so the first is the max.
    var maxVolumeMuscleID: String? { muscles.first?.id }

    func musclePct(_ m: MuscleVolume) -> Double {
        let maxVol = muscles.map(\.volume).max() ?? 0
        return maxVol > 0 ? m.volume / maxVol : 0
    }
}
