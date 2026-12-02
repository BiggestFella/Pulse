import Foundation
import Observation

/// Session Detail model. Loads one logged session and projects it into
/// a receipt: date eyebrow, name, program sub-line, volume + PR stat boxes, and a
/// numbered per-exercise LOG (supersets combined, bodyweight → "BW", failure →
/// "To failure · N"). Footer `duplicate()` / `repeatWorkout()` are hooks only —
/// real behaviour is BAK-14 / builders (out of scope).
@MainActor
@Observable
final class SessionDetailModel {
    enum Phase: Equatable { case loading, loaded, error }

    /// One numbered LOG line. `id` derives from the exercise / superset group
    /// so rows keep a stable identity across reloads and SwiftUI can diff them
    /// instead of remove+insert on every load (BAK-232).
    struct LogRow: Identifiable, Equatable {
        let id: String
        let name: String
        let detail: String       // "15·12·10·8 @ 140kg", "3 rounds", "To failure · 18"
        let volumeLabel: String  // "5.7k", "BW"
        let hasPR: Bool
    }

    /// Full read-only projection of one completed session.
    struct Detail: Equatable {
        let dateEyebrow: String  // "WED · MAY 21 · 58M"
        let name: String         // "Legs"
        let subLine: String      // "PPL · Week 3 · Day 18 · completed"
        let volumeLabel: String  // "12.4"
        let volumeUnit: String   // "K"
        let prCount: Int
        let prSource: String?    // "Back Squat"; nil when prCount == 0
        let log: [LogRow]
    }

    /// Display unit for weight/volume strings (BAK-239) — set by the view from
    /// the app-wide preference before `load()`; all math stays canonical kg.
    var units: Units = .kg

    private(set) var phase: Phase = .loading
    private(set) var session: Detail?

    private(set) var performedSets: [SessionSet] = []
    private(set) var receiptExercises: [Exercise] = []
    private struct ReceiptContext {
        var session: WorkoutSession
        let workout: Workout?
        let activeProgram: Program?
        let allSessions: [WorkoutSession]
    }
    private var receipt: ReceiptContext?
    private var machinesByID: [UUID: Machine] = [:]
    private let machineRepo: (any MachineRepository)?

    private let sessionID: WorkoutSession.ID
    private let sessionRepo: any SessionRepository
    private let workoutRepo: any WorkoutRepository
    private let programRepo: any ProgramRepository
    private let exerciseRepo: any ExerciseRepository
    private let calendar: Calendar
    private let onDuplicate: (WorkoutSession.ID) -> Void
    private let onRepeat: (WorkoutSession.ID) -> Void

    init(sessionID: WorkoutSession.ID,
         sessionRepo: any SessionRepository,
         workoutRepo: any WorkoutRepository,
         programRepo: any ProgramRepository,
         exerciseRepo: any ExerciseRepository,
         machineRepo: (any MachineRepository)? = nil,
         calendar: Calendar = .current,
         onDuplicate: @escaping (WorkoutSession.ID) -> Void = { _ in },
         onRepeat: @escaping (WorkoutSession.ID) -> Void = { _ in }) {
        self.sessionID = sessionID
        self.sessionRepo = sessionRepo
        self.workoutRepo = workoutRepo
        self.programRepo = programRepo
        self.exerciseRepo = exerciseRepo
        self.machineRepo = machineRepo
        self.calendar = calendar
        self.onDuplicate = onDuplicate
        self.onRepeat = onRepeat
    }

    // MARK: - loading

    func load() async {
        phase = .loading
        do {
            // Independent fetches fan out together instead of running serially;
            // only the workout lookup and the name lookup depend on the session
            // (BAK-213).
            async let activeProgramFetch = programRepo.activeProgram()
            async let allSessionsFetch = sessionRepo.fetchSessions(limit: nil)
            guard let session = try await sessionRepo.fetchSession(id: sessionID) else {
                self.session = nil
                phase = .error
                return
            }
            // Names come from the exercises this session actually logged, NOT from
            // `fetchCatalog()`: that excludes archived rows, so an exercise the
            // user has since archived would render every one of its past rows as
            // "Exercise" — permanently, since there is no unarchive. One
            // round-trip for the whole session, and it needs the session's ids,
            // which is why it starts here rather than above.
            async let namedFetch = exerciseRepo.fetchExercises(
                ids: Array(Set(session.sets.map(\.exerciseID))))
            // nil workoutID = the template was deleted after logging (BAK-211);
            // the detail still renders from the session's own data.
            let workout: Workout?
            if let workoutID = session.workoutID {
                workout = try await workoutRepo.fetchWorkout(id: workoutID)
            } else {
                workout = nil
            }
            let (activeProgram, catalog, allSessions) =
                try await (activeProgramFetch, namedFetch, allSessionsFetch)

            receiptExercises = catalog
            for id in Set(session.sets.filter { $0.machineID != nil }.map(\.exerciseID)) {
                _ = try? await correctionMachines(id)
            }
            present(ReceiptContext(session: session, workout: workout, activeProgram: activeProgram,
                                   allSessions: allSessions))
        } catch {
            session = nil
            phase = .error
        }
    }

    func correctionCatalog() async throws -> [Exercise] { try await exerciseRepo.fetchCatalog() }
    func correctionMachines(_ id: UUID) async throws -> [Machine] {
        let options = try await machineRepo?.machines(forExercise: id) ?? []
        for machine in options { machinesByID[machine.id] = machine }
        return options
    }

    func receiptMachineName(_ set: SessionSet) -> String? {
        set.machineID.flatMap { machinesByID[$0]?.name }
    }

    func correctSet(_ set: SessionSet, exercise: Exercise? = nil) async throws {
        guard performedSets.contains(where: { $0.id == set.id }) else { throw RepositoryError.notFound }
        try await sessionRepo.correctSet(set, in: sessionID)
        guard var latest = receipt, let index = latest.session.sets.firstIndex(where: { $0.id == set.id })
        else { throw RepositoryError.notFound }
        latest.session.sets[index] = latest.session.sets[index].applyingCorrection(set)
        if let exercise, !receiptExercises.contains(where: { $0.id == exercise.id }) { receiptExercises.append(exercise) }
        present(latest)
    }

    private func present(_ context: ReceiptContext) {
        receipt = context
        performedSets = context.session.sets.sorted { $0.order < $1.order }
        session = Self.detail(from: context.session, workout: context.workout,
                              activeProgram: context.activeProgram, catalog: receiptExercises,
                              allSessions: context.allSessions, calendar: calendar, units: units)
        phase = .loaded
    }

    func retry() async { await load() }

    // MARK: - PR stat box

    /// "+N"; "+0" when no PR (box still renders, plain style).
    var prValueLabel: String { "+\(session?.prCount ?? 0)" }
    /// PR source name, or em-dash when there's no PR.
    var prSubLabel: String { session?.prSource ?? "—" }
    /// Whether the PR box uses the accent-bordered variant.
    var prIsAccent: Bool { (session?.prCount ?? 0) > 0 }

    // MARK: - footer hooks (real behaviour: BAK-14 / builders)

    func duplicate() { onDuplicate(sessionID) }
    func repeatWorkout() { onRepeat(sessionID) }

    // MARK: - projection

    static func detail(from session: WorkoutSession,
                       workout: Workout?,
                       activeProgram: Program?,
                       catalog: [Exercise],
                       allSessions: [WorkoutSession],
                       calendar: Calendar,
                       units: Units = .kg) -> Detail {
        let nameByExercise = Dictionary(catalog.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let totalVolume = WorkoutAnalytics.sessionVolume(session)
        let compactVolume = VolumeFormatter.compact(totalVolume, unit: units)

        let prIDs = Set(SessionPRs.prExerciseIDs(in: session, allSessions: allSessions))
        let prSource = prIDs.first.flatMap { nameByExercise[$0] }

        let log = logRows(for: session, workout: workout,
                          nameByExercise: nameByExercise, prIDs: prIDs, units: units)

        return Detail(
            dateEyebrow: HistoryFormat.detailEyebrow(session.startedAt, end: session.endedAt, calendar: calendar),
            // Stored snapshot first (survives template deletion/rename, BAK-211).
            name: session.workoutName ?? workout?.name ?? "Workout",
            subLine: subLine(workout: workout, activeProgram: activeProgram,
                             sessionOrdinal: completedOrdinal(of: session, in: allSessions)),
            volumeLabel: compactVolume.value,
            volumeUnit: compactVolume.unit,
            prCount: prIDs.count,
            prSource: prSource,
            log: log)
    }

    /// "PPL · Week N · Day N · completed" when the session's workout is in the
    /// active program; "One-off · completed" otherwise. Week/day come from the
    /// session's ordinal among completed sessions — the same formula the Today
    /// hero card uses — not from the workout's template position, which always
    /// produced "Week 1" (BAK-218).
    private static func subLine(workout: Workout?, activeProgram: Program?,
                                sessionOrdinal: Int) -> String {
        guard let workout, let program = activeProgram,
              program.workouts.contains(where: { $0.id == workout.id }) else {
            return "One-off · completed"
        }
        let label = program.abbreviatedName
        let (week, day) = ProgramWeekDay.weekAndDay(sessionOrdinal: sessionOrdinal,
                                                    perWeek: program.workouts.count)
        return "\(label) · Week \(min(week, program.weeks)) · Day \(day) · completed"
    }

    /// 1-based position of this session among completed sessions, oldest first.
    private static func completedOrdinal(of session: WorkoutSession,
                                         in allSessions: [WorkoutSession]) -> Int {
        let completed = allSessions
            .filter { $0.endedAt != nil }
            .sorted { $0.startedAt < $1.startedAt }
        if let index = completed.firstIndex(where: { $0.id == session.id }) {
            return index + 1
        }
        // Defensive: if the session is missing from the list (e.g. still open),
        // fall back to its chronological position.
        return completed.filter { $0.startedAt <= session.startedAt }.count + 1
    }

    /// One row per logged exercise (in first-appearance order). Superset members
    /// (shared `supersetGroup`) roll into a single combined row.
    static func logRows(for session: WorkoutSession,
                        workout: Workout?,
                        nameByExercise: [Exercise.ID: String],
                        prIDs: Set<Exercise.ID>,
                        units: Units = .kg) -> [LogRow] {
        // Group session sets by exercise, preserving first-seen order.
        var order: [Exercise.ID] = []
        var setsByExercise: [Exercise.ID: [SessionSet]] = [:]
        for set in session.sets.sorted(by: { $0.order < $1.order }) {
            if setsByExercise[set.exerciseID] == nil { order.append(set.exerciseID) }
            setsByExercise[set.exerciseID, default: []].append(set)
        }

        // Superset membership from the workout template.
        let supersetByExercise: [Exercise.ID: String] = {
            guard let workout else { return [:] }
            var map: [Exercise.ID: String] = [:]
            for we in workout.exercises {
                if let group = we.supersetGroup { map[we.exercise.id] = group }
            }
            return map
        }()

        var rows: [LogRow] = []
        var handledGroups: Set<String> = []

        for exID in order {
            if let group = supersetByExercise[exID] {
                guard !handledGroups.contains(group) else { continue }
                handledGroups.insert(group)
                // All exercises in this superset group, in appearance order.
                let memberIDs = order.filter { supersetByExercise[$0] == group }
                let memberSets = memberIDs.flatMap { setsByExercise[$0] ?? [] }
                let rounds = memberSets.filter { WorkoutAnalytics.counts($0.type) }
                    .count / max(memberIDs.count, 1)
                // Same placeholder as the single-exercise branch rather than a
                // `compactMap`: dropping an unresolved member silently turns a
                // two-exercise superset into a one-name title.
                let names = memberIDs.map { nameByExercise[$0] ?? "Exercise" }
                let title = names.joined(separator: " / ") + " superset"
                let volume = memberSets.reduce(0.0) { $0 + WorkoutAnalytics.setVolume($1) }
                rows.append(LogRow(
                    id: "superset-\(group)",
                    name: title,
                    detail: "\(max(rounds, 1)) rounds",
                    volumeLabel: volumeLabel(for: memberSets, volume: volume, units: units),
                    hasPR: memberIDs.contains { prIDs.contains($0) }))
            } else {
                let sets = setsByExercise[exID] ?? []
                let name = nameByExercise[exID] ?? "Exercise"
                let volume = sets.reduce(0.0) { $0 + WorkoutAnalytics.setVolume($1) }
                rows.append(LogRow(
                    id: exID.uuidString,
                    name: name,
                    detail: detailString(for: sets, units: units),
                    volumeLabel: volumeLabel(for: sets, volume: volume, units: units),
                    hasPR: prIDs.contains(exID)))
            }
        }
        return rows
    }

    /// "15·12·10·8 @ 140kg", or "To failure · N" when the set is to-failure,
    /// or "N reps" when there's no weight. Appends "· @RIR n" (floored average
    /// across tagged counting sets) when any counting set carries a recorded RIR.
    private static func detailString(for sets: [SessionSet], units: Units = .kg) -> String {
        if let failure = sets.first(where: { $0.type == .failure }) {
            return "To failure · \(failure.reps)"
        }
        let counting = sets.filter { WorkoutAnalytics.counts($0.type) }
        let rirSuffix = averageRIRSuffix(counting)
        guard !counting.isEmpty else {
            // Only warmups/etc — show the first set's reps.
            if let first = sets.first { return "\(first.reps) reps" }
            return "—"
        }
        let reps = counting.map { String($0.reps) }.joined(separator: "·")
        let weight = counting.map(\.weight).max() ?? 0
        if weight == 0 { return "\(reps) reps" + rirSuffix }
        // Stored weight is canonical kg; display-convert (BAK-239).
        return "\(reps) @ \(WeightFormat.numeral(weight, unit: units))\(units.suffix)" + rirSuffix
    }

    /// " · @RIR n" (floored average over tagged counting sets) or "" when none tagged.
    private static func averageRIRSuffix(_ counting: [SessionSet]) -> String {
        let tagged = counting.compactMap(\.rir)
        guard !tagged.isEmpty else { return "" }
        let avg = tagged.reduce(0, +) / tagged.count   // integer floor
        return " · @RIR \(avg)"
    }

    /// Per-exercise volume figure: "5.7k", "800", or "BW" when all weight is zero.
    private static func volumeLabel(for sets: [SessionSet], volume: Double,
                                    units: Units = .kg) -> String {
        let counting = sets.filter { WorkoutAnalytics.counts($0.type) }
        let allBodyweight = !sets.isEmpty && sets.allSatisfy { $0.weight == 0 }
        if allBodyweight || (volume == 0 && counting.allSatisfy { $0.weight == 0 }) {
            return "BW"
        }
        return VolumeFormatter.abbreviated(volume, unit: units)
    }
}
