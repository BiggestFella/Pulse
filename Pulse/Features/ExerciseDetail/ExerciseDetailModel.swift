import Foundation
import Observation

/// One logged session reduced to what Exercise Detail displays. Derived in the
/// model from `WorkoutSession`/`SessionSet` via `WorkoutAnalytics` so the view
/// stays declarative. `date` is the session start; the view formats the label.
/// `id` is the source session's id so rows keep a stable identity across
/// reloads instead of minting a fresh UUID each time (BAK-232).
struct ExerciseSessionSummary: Equatable, Identifiable {
    var id: WorkoutSession.ID { sessionID }
    var sessionID: WorkoutSession.ID
    var date: Date
    var repLine: String       // e.g. "12 · 10 · 8" (counting sets only)
    var topWeight: Double     // heaviest counting set, kg (0 = bodyweight)
    var volume: Double        // total counting-set volume (kg · reps)
}

/// All-time personal best top set for the exercise (nil when bodyweight / none).
/// Derived from `PRRepository` (est-1RM via Epley) — not stored.
struct ExerciseDetailPB: Equatable {
    var topWeight: Double
    var reps: Int
    /// Epley est-1RM for the PB set — reused from the derived `PersonalRecord`,
    /// not recomputed here (single source of truth in `WorkoutAnalytics`).
    var estimatedOneRepMax: Double
    var date: Date
}

/// A selectable variation pill ("All" + named variations). `id` derives from
/// the variation so pills keep a stable identity across reloads (BAK-232).
struct VariationOption: Equatable, Identifiable {
    var id: String { variationID?.uuidString ?? "all" }
    var label: String
    var variationID: Variation.ID?   // nil for the "All" pill
}

enum ExerciseDetailPhase: Equatable {
    case loading, loaded, empty
    case error(String)
}

/// Read-only Exercise Detail screen model. Composes the merged BAK-6
/// repositories: `ExerciseRepository` (catalog), `SessionRepository`
/// (per-exercise history → summaries), `PRRepository` (derived PB), and
/// `StatsRepository` (ranged e1RM trend, BAK-240). All weight math goes
/// through `WorkoutAnalytics`; weight strings through `WeightFormat`.
/// Variation pills are cosmetic in v1 (product decision Open Q1).
@MainActor
@Observable
final class ExerciseDetailModel {
    let exerciseID: Exercise.ID
    private let exerciseRepo: any ExerciseRepository
    private let sessionRepo: any SessionRepository
    private let prRepo: any PRRepository
    private let statsRepo: any StatsRepository
    private let window = 4

    var phase: ExerciseDetailPhase = .loading
    var exercise: Exercise?
    var personalBest: ExerciseDetailPB?
    var sessions: [ExerciseSessionSummary] = []
    var variations: [VariationOption] = [VariationOption(label: "All", variationID: nil)]
    var selectedVariationIndex = 0

    /// e1RM trend (BAK-240): per-session best est-1RM within `e1rmRange`,
    /// oldest → newest, canonical kg. Variation pills stay cosmetic in v1
    /// (product decision Open Q1), so the series spans all variations.
    private(set) var e1rmSeries: [E1RMPoint] = []
    private(set) var e1rmRange: StatRange = .defaultRange

    /// Most recent in-flight series load, so a newer range selection supersedes
    /// an older one and a slow stale response can never win (BAK-222). Same
    /// pattern as `StatsModel.load()`.
    private var inFlightSeriesLoad: Task<Void, Never>?

    init(exerciseID: Exercise.ID,
         exerciseRepo: any ExerciseRepository,
         sessionRepo: any SessionRepository,
         prRepo: any PRRepository,
         statsRepo: any StatsRepository) {
        self.exerciseID = exerciseID
        self.exerciseRepo = exerciseRepo
        self.sessionRepo = sessionRepo
        self.prRepo = prRepo
        self.statsRepo = statsRepo
    }

    // MARK: - Derived

    /// The repository the exercise editor writes through — the same one this
    /// screen reads from, so the view needs no second injection path.
    var editorRepository: any ExerciseRepository { exerciseRepo }

    /// Only the user's own exercises can be renamed, re-grouped or archived;
    /// adding a variation and taking a private note work on curated rows too.
    var canEditExercise: Bool { exercise?.isCustom == true }

    var showsVariationPills: Bool { variations.count > 1 }
    var showsPersonalBest: Bool { personalBest != nil }

    /// Chart scaling denominator — never zero (avoids div-by-zero / invisible bars).
    var maxVolume: Double { max(1, sessions.map(\.volume).max() ?? 0) }

    /// "<MUSCLE GROUP> · <EQUIPMENT>" eyebrow, uppercase. Equipment is resolved
    /// from the variation set (the merged `Exercise` carries equipment on its
    /// `Variation`s), falling back to "—" when unknown.
    var eyebrowText: String {
        guard let ex = exercise else { return "" }
        return "\(ex.muscleGroup.uppercased()) · \(equipmentLabel(ex))"
    }

    private func equipmentLabel(_ ex: Exercise) -> String {
        // Prefer an explicit equipment tag on the default/first variation; else
        // use the first variation's name (the mock catalog encodes equipment as
        // the variation name, e.g. "Barbell"); else a neutral dash.
        if let v = ex.variations.first {
            return (v.equipment ?? v.name).uppercased()
        }
        return "—"
    }

    // MARK: - Load

    func load() async {
        phase = .loading
        do {
            guard let ex = try await exerciseRepo.fetchExercise(id: exerciseID) else {
                clear()
                phase = .error("Couldn’t find this exercise.")
                return
            }
            self.exercise = ex
            // Deliberately NOT `ExercisePickerLogic.selectableVariations(ex)`.
            // These pills filter *history*, they don't prescribe anything: a
            // variation the user trained and has since archived is still a
            // meaningful lens on their own logged sets, and hiding it would make
            // that history unreachable. Spec decision 4's "disappears from pick
            // lists and Library browse" is about places you *choose* a variation.
            self.variations = [VariationOption(label: "All", variationID: nil)]
                + ex.variations.map { VariationOption(label: $0.name, variationID: $0.id) }
            self.selectedVariationIndex = ex.variations.isEmpty ? 0 : 1

            // The three history fetches are independent — fan out (BAK-213).
            // The e1RM series goes through the shared supersede-guarded path so
            // a range switch racing the initial load can't be clobbered (BAK-222).
            async let loggedFetch = sessionRepo.lastSessions(forExercise: exerciseID, limit: window)
            async let pbFetch = derivePB()
            async let seriesLoad: Void = reloadE1RMSeries()
            let (logged, pb, _) = try await (loggedFetch, pbFetch, seriesLoad)
            self.sessions = logged.map { summarize($0) }
            self.personalBest = pb

            phase = sessions.isEmpty ? .empty : .loaded
        } catch {
            clear()
            phase = .error("Couldn’t load this exercise. Pull to retry.")
        }
    }

    func retry() async { await load() }

    /// v1: cosmetic — updates the selection without re-querying history.
    func selectVariation(_ index: Int) {
        guard variations.indices.contains(index) else { return }
        selectedVariationIndex = index
    }

    // MARK: - e1RM trend (BAK-240)

    /// Switch the trend range and refetch just the series (the rest of the
    /// screen is range-independent).
    func selectE1RMRange(_ range: StatRange) async {
        guard range != e1rmRange else { return }
        e1rmRange = range
        await reloadE1RMSeries()
    }

    /// Fetches the series for the current range, superseding any in-flight
    /// fetch (BAK-222). A failure clears the series — the section falls back to
    /// its "not enough data" placeholder without disturbing the screen phase.
    private func reloadE1RMSeries() async {
        inFlightSeriesLoad?.cancel()
        let range = e1rmRange
        let task = Task { @MainActor in
            do {
                let series = try await statsRepo.e1rmSeries(exercise: exerciseID, range: range)
                try Task.checkCancellation()   // superseded? leave state to the newer load
                e1rmSeries = series
            } catch is CancellationError {
                // A newer load took over; don't clobber its state.
            } catch {
                guard !Task.isCancelled else { return }
                e1rmSeries = []
            }
        }
        inFlightSeriesLoad = task
        await task.value
    }

    /// A trend needs at least two sessions to draw.
    var showsE1RMChart: Bool { e1rmSeries.count >= 2 }

    /// Chart scaling denominator — never zero (same floor as `maxVolume`).
    var e1rmChartMax: Double { max(1, e1rmSeries.map(\.e1rm).max() ?? 0) }

    /// Normalized 0…1 bar heights, oldest → newest, for `MiniBarChart`.
    var e1rmChartFractions: [Double] { e1rmSeries.map { $0.e1rm / e1rmChartMax } }

    /// Latest session's e1RM (kg) — the section's WeightFormat caption.
    var latestE1RM: Double? { e1rmSeries.last?.e1rm }

    /// Sessions that set a new best e1RM within the series, for accent-marked
    /// bars. Derived from the series itself (strict running max) rather than a
    /// second `PRRepository` fetch — the fetched window already holds the data,
    /// and the all-time PR query can't say which *sessions* were records at the
    /// time. The first point is the baseline, never marked: the series is
    /// range-scoped, so pre-window history may be higher.
    var e1rmPRIndices: Set<Int> { Self.prIndices(forE1RMs: e1rmSeries.map(\.e1rm)) }

    /// "UP 12% SINCE APR" / "DOWN 4% SINCE JUN" / "FLAT SINCE MAY" — first→last
    /// delta over the visible range. nil with fewer than two points or no
    /// positive baseline (renders nothing).
    var e1rmDeltaText: String? {
        guard showsE1RMChart,
              let first = e1rmSeries.first, let last = e1rmSeries.last,
              let pct = Self.delta(first: first.e1rm, last: last.e1rm) else { return nil }
        let since = "SINCE \(SessionDateLabel.month(first.date))"
        guard pct != 0 else { return "FLAT \(since)" }
        return "\(pct > 0 ? "UP" : "DOWN") \(abs(pct))% \(since)"
    }

    /// Pure, testable delta: % change of `last` vs `first`, rounded to a whole
    /// percent. nil when there's no positive baseline to compare against.
    static func delta(first: Double, last: Double) -> Int? {
        guard first > 0 else { return nil }
        return Int((((last - first) / first) * 100).rounded())
    }

    /// Pure, testable PR marking: indices whose value strictly exceeds every
    /// earlier value (running max). Index 0 is the baseline — never marked.
    static func prIndices(forE1RMs values: [Double]) -> Set<Int> {
        guard var runningMax = values.first else { return [] }
        var out: Set<Int> = []
        for (index, value) in values.enumerated().dropFirst() where value > runningMax {
            out.insert(index)
            runningMax = value
        }
        return out
    }

    // MARK: - Derivation helpers

    private func clear() {
        sessions = []
        personalBest = nil
        // Cancel any straggling series fetch so it can't repopulate the chart
        // after the screen has moved to an error state.
        inFlightSeriesLoad?.cancel()
        e1rmSeries = []
    }

    /// Reduce a session's sets for this exercise into a display summary.
    private func summarize(_ session: WorkoutSession) -> ExerciseSessionSummary {
        let sets = session.sets.filter { $0.exerciseID == exerciseID }
        let counting = sets.filter { WorkoutAnalytics.counts($0.type) }
        var repLine = counting.map { String($0.reps) }.joined(separator: " · ")
        // Fold a floored-average RIR onto the rep line when any counting set is tagged.
        let tagged = counting.compactMap(\.rir)
        if !tagged.isEmpty {
            repLine += "  @RIR \(tagged.reduce(0, +) / tagged.count)"
        }
        let topWeight = WorkoutAnalytics.topWorkingWeight(in: sets) ?? 0
        let volume = WorkoutAnalytics.volume(of: sets)
        return ExerciseSessionSummary(sessionID: session.id,
                                      date: session.startedAt, repLine: repLine,
                                      topWeight: topWeight, volume: volume)
    }

    /// PB = the all-time best set (est-1RM) for this exercise from `PRRepository`.
    /// nil when bodyweight (weight 0) or no record.
    private func derivePB() async throws -> ExerciseDetailPB? {
        guard let record = try await prRepo.personalBest(forExercise: exerciseID),
              record.weight > 0 else { return nil }
        return ExerciseDetailPB(topWeight: record.weight,
                                reps: record.reps,
                                estimatedOneRepMax: record.estimatedOneRepMax,
                                date: record.achievedAt)
    }
}
