import Foundation
import Observation

/// A session-only swap override for one exercise slot: which exercise is shown
/// and which variation of it. Session-only — never edits the saved workout.
/// `Codable` so an in-progress session (with its swaps) survives being written
/// to disk and rehydrated after the app is terminated in the background (BAK-265).
struct ExerciseSelection: Equatable, Codable {
    var exercise: Exercise
    var variationID: Variation.ID?
}

/// Main-actor isolated: the whole session engine is observed UI state, and its
/// async loaders (`attemptSave`, `loadCatalog`, `loadPRBaselines`,
/// `loadSuggestion`) mutate that state — without the annotation they'd hop to
/// the global executor and race the main-thread mutations (BAK-208).
@MainActor
@Observable
final class ActiveWorkoutModel {
    /// `String`-backed + `Codable` so the current phase can be snapshotted to
    /// disk and restored after a background termination (BAK-265).
    enum Phase: String, Codable { case pre, active, rest, summary }
    enum ActiveSheet: Identifiable { case swap, history, jump, machine, add, editLog; var id: Self { self } }

    /// Persisting the finished session (BAK-31). The summary drives the Done
    /// button off this so a failed save is *visible* and *retryable* instead of
    /// silently dropping the workout. `.pendingSync` (BAK-32) is the calm offline
    /// outcome: the session is safely buffered on-device and will sync later, so
    /// the flow finishes normally rather than blocking on `.failed`.
    enum SaveState: Equatable { case idle, saving, saved, pendingSync, failed(String) }

    // dependencies (flow-local repository protocols only — never Supabase)
    private let exerciseRepo: SwapCatalogProviding
    /// The full exercise repository, when the host has one to give. `exerciseRepo`
    /// is deliberately a read-only `SwapCatalogProviding` seam, so creating a
    /// custom exercise from the Swap sheet needs this separate, optional
    /// dependency — nil simply hides the picker's create row.
    private let editorRepo: (any ExerciseRepository)?
    private let historyRepo: HistoryRepository
    private var sessionScope: PendingSessionStore.Scope?
    var belongsToCurrentAccount: Bool { sessionScope == store.scope && sessionScope != nil }
    private let sessionWriter: SessionWriter
    private let restCue: RestCuePlaying
    private let restNotifier: RestEndNotificationScheduling
    /// Durable snapshot of the in-progress session so a background termination
    /// doesn't lose it (BAK-265). No-op on the test/preview/`-uiMock` path.
    private let store: ActiveSessionPersisting

    // session state
    /// Empty placeholder until `startWorkout` provides the real workout —
    /// `isActive` gates every entry into the flow, so it is never rendered.
    /// (Was `ActiveWorkoutSample.workout`; the sample must never reach
    /// production state — BAK-185.)
    private(set) var workout = Workout(name: "", order: 0, exercises: [])
    private(set) var steps: [WorkoutStep] = []
    private(set) var phase: Phase = .pre
    private(set) var stepIdx: Int = 0
    private(set) var doneSteps: Set<Int> = []
    private(set) var swaps: [Int: ExerciseSelection] = [:]
    private(set) var loggedSets: [Int: SessionSet] = [:]

    private var sessionID = UUID()
    private var stepOrder: [Int] = []
    private var templateStepCount = 0
    private var recordedMachineNames: [UUID: String] = [:]
    private var recordedExercises: [UUID: Exercise] = [:]
    private(set) var correctionRevision = 0
    private var correctedSetIDs: Set<UUID> = []

    // machine tagging (BAK-311)
    /// Machines repository, when the host has one to give. nil (previews, most
    /// unit-test wirings) hides every machine affordance.
    private let machineRepo: (any MachineRepository)?
    /// Fetched machines per displayed-exercise id, archived included (history
    /// rows resolve archived names); pickers filter to active. Fetched once per
    /// exercise (`ensureMachines`) and kept for the model's lifetime; the
    /// picker-sheet write paths (`addMachine`/`renameMachine`/`archiveMachine`)
    /// patch it in place, so it never goes stale within a run.
    private(set) var machinesByExercise: [Exercise.ID: [Machine]] = [:]
    /// The machine tag each exercise *slot* will stamp on its logged sets.
    /// Slot-keyed like `swaps`: you rarely change machines between sets, so a
    /// selection sticks for the exercise's remaining sets. Absent slot = not
    /// yet seeded; a stored nil (via `selectMachine(nil,...)`) = explicitly
    /// untagged, which the default seeding must not overwrite.
    private(set) var machineSelections: [Int: Machine.ID?] = [:]

    // Full exercise catalog for the Swap picker (grouped by muscle). Loaded lazily
    // when the sheet first opens; mirrors the builder's picker state.
    private(set) var catalog: [BuilderCatalogGroup] = []
    private(set) var catalogLoading = false
    private(set) var catalogError: String? = nil
    private(set) var startedAt: Date = .now
    var activeSheet: ActiveSheet?
    /// false when no session is running (drives the app-shell takeover branch).
    private(set) var isActive: Bool = false

    /// Save lifecycle for the finished session, and the session held pending so a
    /// failed save can be retried without losing the logged work (BAK-31).
    private(set) var saveState: SaveState = .idle
    private var pendingSession: WorkoutSession?

    // rest state (absolute end is Live-Activity-friendly). The effective rest is the
    // workout's own override, else the user's global default (synced by AppShell).
    var defaultRestSeconds: Int = 90
    var restTotal: TimeInterval { TimeInterval(workout.restSeconds ?? defaultRestSeconds) }
    private(set) var restEndsAt: Date?
    /// Mirrors `UserSettings.soundOnRestEnd`. When false, no cues fire (rest still
    /// advances normally). Settable so the app shell can sync it from settings.
    var soundOnRestEnd: Bool
    /// Edge-trigger guard: true once `warn()` has fired for the current rest.
    /// Re-armed to false on `startRest` and on any `adjustRest` that pushes
    /// remaining back above the 10s warn threshold.
    private(set) var didWarn = false

    // baseline est-1RM per exercise for PR detection (loaded from history)
    private var prBaseline: [Exercise.ID: Double] = [:]

    /// Last logged working weight per exercise, cached from the same history
    /// fetches that drive the PR baselines and step suggestions. The weight seeds
    /// fall back to this — never to the `ActiveWorkoutSample` table, whose
    /// fictitious weights leaked into real history via the watch log path (BAK-185).
    private var lastWorkingWeights: [WorkoutSetup: Double] = [:]
    private(set) var targetHistory: HistoricSetGroup?
    private(set) var historyUnavailable = false
    private(set) var targetLoaded = false
    private var historyRevision = 0
    private(set) var targetRevision = 0
    private(set) var watchTargetID = UUID()
    var canConfirmWatchTarget: Bool {
        targetLoaded && !historyUnavailable && (selectedMachineID(forExercise: currentStep.exIdx) == nil || targetHistory != nil || seedWeight > 0)
    }
    private var sessionGeneration = UUID()
    private(set) var conventionOverrides: [Int: LoadConvention] = [:]
    var machineError: String?

    // progression
    /// Mirrors `UserSettings.autoProgressWeight`. Default true so existing call
    /// sites compile; `AppShell` seeds the default at init and overwrites it with
    /// the user's persisted value once async settings load (BAK-44). Read per-step
    /// in `suggestion(forStep:history:)`, so a late update takes effect.
    var autoProgress: Bool
    /// Mirrors `UserSettings.units` (BAK-239). Display/input conversion only —
    /// every weight in this engine (seeds, logged sets, baselines, snapshots)
    /// stays canonical kg. `AppShell` seeds it once settings load and keeps it
    /// in sync when the You tab changes the preference.
    var units: Units = .kg
    /// Shortened sessions prompt for rotation credit only for a workout in the configured cycle.
    var rotationWorkoutIDs: Set<UUID> = []
    /// Default kg increment for v1 (single value; per-movement is an Open Question).
    private let progressionIncrement: Double = 2.5
    /// Suggestion for the current step, loaded async from history. `nil` until
    /// loaded or when no suggestion applies (no history / non-working set).
    /// Lifecycle is owned by the model (BAK-229): every step change clears it
    /// *synchronously* (before any sync snapshot can be built) and kicks a
    /// reload — the view only awaits the load to seed its steppers.
    private(set) var currentSuggestion: ProgressionSuggestion?
    /// In-flight suggestion reload for the current step; superseded (cancelled
    /// and replaced) on every step change.
    private var suggestionTask: Task<Void, Never>?

    init(exerciseRepo: SwapCatalogProviding,
         historyRepo: HistoryRepository,
         sessionWriter: SessionWriter,
         restCue: RestCuePlaying = NoopRestCueService(),
         restNotifier: RestEndNotificationScheduling = NoopRestEndNotificationScheduler(),
         store: ActiveSessionPersisting = NoopActiveSessionStore(),
         soundOnRestEnd: Bool = true,
         autoProgress: Bool = true,
         editorRepo: (any ExerciseRepository)? = nil,
         machineRepo: (any MachineRepository)? = nil) {
        self.exerciseRepo = exerciseRepo
        self.editorRepo = editorRepo
        self.historyRepo = historyRepo
        self.sessionWriter = sessionWriter
        self.restCue = restCue
        self.restNotifier = restNotifier
        self.store = store
        self.soundOnRestEnd = soundOnRestEnd
        self.autoProgress = autoProgress
        self.machineRepo = machineRepo
    }

    var positionRepository: (any PositionRepository)?
    var positionRevision = 0

    // MARK: - lifecycle

    func startWorkout(_ w: Workout) {
        // An exercise-less (or all-sets-empty) workout has no steps to run, and
        // `currentStep` force-indexes `steps` — starting would crash from any of
        // the unguarded entry points (Today hero, Plan tab, widget deep link).
        // Guard once here so every caller is covered (BAK-220).
        let builtSteps = buildSteps(w)
        guard !w.exercises.isEmpty, !builtSteps.isEmpty else { return }
        sessionScope = store.scope
        sessionGeneration = UUID()
        machinesByExercise = [:]
        conventionOverrides = [:]
        machineError = nil
        targetHistory = nil
        targetLoaded = false
        historyUnavailable = false
        sessionID = UUID()
        workout = w
        steps = builtSteps
        stepOrder = Array(steps.indices)
        templateStepCount = steps.count
        recordedMachineNames = [:]
        recordedExercises = [:]
        correctedSetIDs = []
        phase = .pre
        stepIdx = 0
        doneSteps = []
        swaps = [:]
        machineSelections = [:]
        loggedSets = [:]
        startedAt = .now
        restEndsAt = nil
        isActive = true
        activeSheet = nil
        saveState = .idle
        pendingSession = nil
        suggestionTask?.cancel()
        suggestionTask = nil
        currentSuggestion = nil
        lastWorkingWeights = [:]
        persist()
    }

    func beginSets() { phase = .active; persist() }

    /// Rehydrate a session persisted before a background termination (BAK-265),
    /// dropping the user straight back into the flow via `isActive`. Steps are
    /// rebuilt from the stored workout (never persisted — they're derived), and
    /// the same guard as `startWorkout` rejects a snapshot that no longer yields
    /// runnable steps. History-derived state (PR baselines, the current
    /// suggestion) reloads from the repositories: `ActiveWorkoutFlowView`'s
    /// `.task`/`onAppear` calls `loadPRBaselines()` and the suggestion reload
    /// fires here for the restored step.
    func restore(from snapshot: ActiveSessionSnapshot) {
        guard store.owns(snapshot) else { return }
        let builtSteps = buildSteps(snapshot.workout)
        guard !snapshot.workout.exercises.isEmpty, !builtSteps.isEmpty else {
            store.clear(); return
        }
        sessionScope = store.scope
        sessionGeneration = UUID()
        machinesByExercise = [:]
        machineError = nil
        conventionOverrides = snapshot.conventionOverrides ?? [:]
        sessionID = snapshot.sessionID ?? UUID()
        workout = snapshot.workout
        steps = builtSteps
        if let saved = snapshot.stepOrder, saved.count == steps.count, Set(saved) == Set(steps.indices) {
            stepOrder = saved
        } else {
            stepOrder = Array(steps.indices)
        }
        templateStepCount = snapshot.templateStepCount ?? steps.count
        recordedMachineNames = snapshot.recordedMachineNames ?? [:]
        recordedExercises = snapshot.recordedExercises ?? [:]
        correctedSetIDs = snapshot.correctedSetIDs ?? []
        phase = snapshot.phase
        stepIdx = min(max(snapshot.stepIdx, 0), builtSteps.count - 1)
        doneSteps = snapshot.doneSteps
        swaps = snapshot.swaps
        machineSelections = snapshot.machineSelections
        for slot in workout.exercises.indices where !allowsMachineTagging(forExercise: slot) {
            if (machineSelections[slot] ?? nil) != nil {
                machineSelections.removeValue(forKey: slot)
                conventionOverrides.removeValue(forKey: slot)
            }
        }
        loggedSets = snapshot.loggedSets
        startedAt = snapshot.startedAt
        restEndsAt = snapshot.restEndsAt
        isActive = true
        activeSheet = nil
        pendingSession = snapshot.finishingSession
        if pendingSession != nil {
            phase = .summary
            saveState = .failed("Your finished session is ready to retry.")
        } else {
            saveState = .idle
        }
        lastWorkingWeights = [:]
        reloadSuggestion()
        // Re-arm the background rest-end cue for a rest we resumed into (a stray
        // request from the previous run is replaced; a past end just fires/clears).
        if phase == .rest, soundOnRestEnd { restNotifier.schedule(restEndsAt: restEndsAt, now: .now) }
        persist()   // rewrite so the resumed session is what's stored from here on
    }

    /// The current in-progress session as a durable snapshot (BAK-265).
    var snapshot: ActiveSessionSnapshot {
        ActiveSessionSnapshot(workout: workout, phase: phase, stepIdx: stepIdx,
                              doneSteps: doneSteps, swaps: swaps, loggedSets: loggedSets,
                              startedAt: startedAt, restEndsAt: restEndsAt,
                              machineSelections: machineSelections, conventionOverrides: conventionOverrides, finishingSession: pendingSession, ownerID: sessionScope?.owner, sessionID: sessionID, stepOrder: stepOrder,
                              templateStepCount: templateStepCount, recordedMachineNames: recordedMachineNames,
                              recordedExercises: recordedExercises,
                              correctedSetIDs: correctedSetIDs)
    }

    /// Persist the running session after a state change. Guarded on `isActive` so
    /// teardown transitions (which flip it false first) never re-write a session
    /// that `endWorkout` is about to clear.
    private func persist() {
        guard isActive, saveState == .idle else { return }
        store.save(snapshot)
    }

    func endWorkout() {
        sessionGeneration = UUID()
        isActive = false
        phase = .pre
        activeSheet = nil
        // The session is finished, saved, or abandoned — drop the durable snapshot
        // so it can't resurface as a resume prompt on the next launch (BAK-265).
        if belongsToCurrentAccount { store.clear() }
        suggestionTask?.cancel()
        // Safety net: abandoning mid-rest (back button, save success during
        // rest) must still hand the audio session back so other apps' audio
        // isn't left ducked (BAK-230). Idle-guarded in the service, so a cue
        // that is still sounding finishes and deactivates itself.
        restCue.teardown()
        // Same safety net for the pending rest-end notification (BAK-237):
        // abandoning mid-rest must not leave a "Rest over" banner to fire
        // after the session is gone.
        restNotifier.schedule(restEndsAt: nil, now: .now)
    }

    /// Persists the finished session (sets stamped with their variation). On
    /// success it tears down the takeover; on failure it surfaces `.failed` and
    /// keeps the session pending so the summary can offer a retry — the workout
    /// is never silently dropped (BAK-31). Called from the summary's Done button.
    func finishAndSave(now: Date = .now, countShortenedSession: Bool = false) async {
        guard saveState != .saving, saveState != .pendingSync, saveState != .saved else { return }
        if pendingSession != nil { await retrySave(); return }
        let sets = loggedSets.values.sorted { $0.order < $1.order }
        pendingSession = WorkoutSession(id: sessionID, workoutID: workout.id, workoutName: workout.name,
                                        startedAt: startedAt, endedAt: now, sets: sets,
                                        countsTowardRotation: !sets.isEmpty && (sets.count == steps.count || countShortenedSession))
        await attemptSave()
    }

    /// Re-attempt a previously failed save, reusing the held session so the
    /// original end time and logged sets are preserved.
    var finalizedRotationChoice: Bool? { pendingSession?.countsTowardRotation }

    func retrySave() async {
        guard saveState != .saving else { return }
        await attemptSave()
    }

    private func attemptSave() async {
        guard let session = pendingSession else { return }
        let generation = sessionGeneration
        saveState = .saving
        do {
            guard belongsToCurrentAccount else { throw PendingSessionAccountError() }
            try store.saveFinishing(snapshot)
            try await BufferedSessionAccount.$owner.withValue(sessionScope?.owner) {
                try await sessionWriter.save(session)
            }
            guard generation == sessionGeneration else { return }
            saveState = .saved
            pendingSession = nil
            endWorkout()
        } catch {
            guard generation == sessionGeneration else { return }
            // BAK-32: an offline failure means the writer has buffered the session
            // on-device (it will sync when connectivity returns), so we surface a
            // calm "saved on device" note and let the summary's Done button tear
            // the takeover down. Any other error keeps the blocking BAK-31 retry UI.
            if SaveClassification.isOffline(error) {
                saveState = .pendingSync
                if belongsToCurrentAccount { store.clear() }
                pendingSession = nil
            } else {
                print("[Pulse] session save failed: \(error)")
                saveState = .failed(SaveClassification.failureMessage(for: error))
            }
        }
    }

    // MARK: - logging / transitions

    func logSet(reps: Int, weight: Double, rir: Int? = nil, partials: Int? = nil, now: Date = .now) {
        guard !steps.isEmpty, phase == .active || phase == .pre, loggedSets[stepIdx] == nil else { return }
        let step = steps[stepIdx]
        let type = currentSet?.type ?? .working
        let exID = displayedExercise(forExercise: step.exIdx).id
        let varID = displayedVariationID(forExercise: step.exIdx)
        recordedExercises[exID] = displayedExercise(forExercise: step.exIdx)
        let performedOrder = (loggedSets.values.map(\.order).max() ?? -1) + 1
        loggedSets[stepIdx] = SessionSet(exerciseID: exID, variationID: varID, order: performedOrder,
                                         reps: reps, weight: weight, type: type, rir: rir,
                                         machineID: selectedMachineID(forExercise: step.exIdx),
                                         loadConvention: setup(for: step.exIdx).convention,
                                         templateOrder: stepIdx < templateStepCount ? stepIdx : nil,
                                         partialReps: partials.flatMap { $0 > 0 ? $0 : nil })
        if let set = loggedSets[stepIdx], let id = set.machineID { recordedMachineNames[id] = receiptMachineName(set) }
        doneSteps.insert(stepIdx)

        if nextStepIndex == nil {
            phase = .summary
        } else if restsAfterCurrentSet {
            startRest(now: now)
            phase = .rest
        } else if let nextStepIndex {
            stepIdx = nextStepIndex
            phase = .active
            reloadSuggestion()
        }
        persist()
    }

    /// Rest finished (auto at 0) or "Skip rest" — advance, clamp, back to active.
    /// Guarded so a stray `TimelineView` tick after we've left rest is a no-op.
    /// Plays the end cue only on a natural finish (remaining <= 0); Skip is silent.
    func afterRest(now: Date = .now) {
        guard phase == .rest else { return }
        let ended = remainingRest(now: now) <= 0
        if ended, soundOnRestEnd { restCue.end() }
        restCue.teardown()
        // Rest is over in-app (natural finish or Skip): the pending rest-end
        // notification is stale either way — the chime just played (or Skip
        // made the cue moot) — so clear it (BAK-237). The scheduler's
        // `willPresent` suppression covers the fire-vs-cancel race at 0.
        restNotifier.schedule(restEndsAt: nil, now: now)
        guard let nextStepIndex else { finishEarly(); return }
        stepIdx = nextStepIndex
        restEndsAt = nil
        phase = .active
        reloadSuggestion()
        persist()
    }

    /// Skip the current set without logging it. On the final step there is
    /// nothing left to advance to, so Skip finishes into the summary (mirroring
    /// logSet's last-step transition) instead of clamping into a dead end where
    /// the button appears broken (BAK-219). Reaches here from the in-app footer
    /// button and the watch's `.skipSet` command alike.
    func skipSet() {
        guard !steps.isEmpty else { return }
        guard let nextStepIndex else {
            phase = .summary
            persist()
            return
        }
        stepIdx = nextStepIndex
        phase = .active
        reloadSuggestion()
        persist()
    }

    private func startRest(now: Date) {
        restEndsAt = now.addingTimeInterval(restTotal)
        didWarn = false
        restCue.prepare()
        // BAK-237: when the app leaves the foreground, `RestView`'s
        // TimelineView stops ticking (BAK-209), so `afterRest` never fires and
        // the chime can't play — a local notification at `restEndsAt` cues a
        // locked/pocketed phone instead. Gated like the other cues: sound off
        // means no cues at all (the rest ring still advances).
        if soundOnRestEnd { restNotifier.schedule(restEndsAt: restEndsAt, now: now) }
    }

    /// Driven from `RestView`'s `onChange(of: context.date)` on every timeline
    /// tick while resting — never from inside body evaluation (BAK-209).
    /// Computes remaining time, fires the warn cue once at <= 10s and the end
    /// transition at <= 0, and returns the remaining seconds. Edge-triggering
    /// lives here (not the view) so the 0.2s cadence and stray ticks can't
    /// double-fire.
    @discardableResult
    func tick(now: Date = .now) -> TimeInterval {
        let remaining = remainingRest(now: now)
        guard phase == .rest else { return remaining }
        if remaining <= 10, !didWarn {
            didWarn = true
            if soundOnRestEnd { restCue.warn() }
        }
        if remaining <= 0 {
            afterRest(now: now)
        }
        return remaining
    }

    func adjustRest(_ delta: TimeInterval, now: Date = .now) {
        guard let end = restEndsAt else { return }
        let newRemaining = max(0, end.timeIntervalSince(now) + delta)
        restEndsAt = now.addingTimeInterval(newRemaining)
        // Re-arm the warn if the adjustment pushed us back above the warn window,
        // so a later descent through 10s warns again.
        if newRemaining > 10 { didWarn = false }
        // Keep the background notification aligned with the adjusted end
        // (BAK-237) — schedule() replaces the pending request wholesale.
        if soundOnRestEnd { restNotifier.schedule(restEndsAt: restEndsAt, now: now) }
        persist()   // the resumed rest must count down to the adjusted end (BAK-265)
    }

    func remainingRest(now: Date = .now) -> TimeInterval {
        RestClock.remaining(endsAt: restEndsAt, now: now)
    }

    // MARK: - jump / swap

    var performedSets: [SessionSet] { loggedSets.values.sorted { $0.order < $1.order } }
    var outstandingStepCount: Int { stepOrder.filter { !doneSteps.contains($0) }.count }
    var currentSlotIsPlanned: Bool { stepIdx < templateStepCount }
    var canDefer: Bool {
        stepOrder.contains { !doneSteps.contains($0) && steps[$0].exIdx != currentStep.exIdx }
    }

    func deferCurrentExercise() {
        guard phase == .active, canDefer else { return }
        let slot = currentStep.exIdx
        let deferred = stepOrder.filter { steps[$0].exIdx == slot && !doneSteps.contains($0) }
        let moved = Set(deferred)
        stepOrder = stepOrder.filter { !moved.contains($0) } + deferred
        resumeOutstanding()
    }

    func resumeOutstanding() {
        guard saveState == .idle else { return }
        guard let idx = stepOrder.first(where: { !doneSteps.contains($0) }) else { return }
        move(to: idx)
    }

    func finishEarly() {
        guard saveState == .idle, isActive else { return }
        cancelRest()
        activeSheet = nil
        phase = .summary
        persist()
    }

    private func cancelRest() {
        guard phase == .rest else { return }
        restEndsAt = nil
        restCue.teardown()
        restNotifier.schedule(restEndsAt: nil, now: .now)
    }

    /// Append to the in-progress copy. Existing step indices stay stable, including
    /// interleaved supersets. The saved template is never written.
    func addExercise(_ exercise: Exercise, variationID: UUID?) {
        let oldCount = steps.count
        workout.exercises.append(WorkoutExercise(exercise: exercise, variationID: variationID,
                                                 supersetGroup: nil,
                                                 sets: [SetSpec(reps: 10, rir: 2, type: .working)]))
        steps = buildSteps(workout)
        let insertion = stepOrder.firstIndex(of: stepIdx) ?? stepOrder.endIndex
        stepOrder.insert(oldCount, at: insertion)
        move(to: oldCount)
    }

    func correctSet(_ corrected: SessionSet, exercise: Exercise) {
        guard saveState == .idle else { return }
        guard let logged = loggedSets.first(where: { $0.value.id == corrected.id }),
              corrected.exerciseID == exercise.id else { return }
        loggedSets[logged.key] = logged.value.applyingCorrection(corrected)
        recordedExercises[exercise.id] = exercise
        if let id = corrected.machineID { recordedMachineNames[id] = receiptMachineName(corrected) }
        correctedSetIDs.insert(corrected.id)
        correctionRevision += 1
        reloadSuggestion()
        persist()
    }

    var receiptExercises: [Exercise] {
        var all = recordedExercises
        for idx in workout.exercises.indices {
            let planned = workout.exercises[idx].exercise
            all[planned.id] = planned
            let ex = displayedExercise(forExercise: idx)
            all[ex.id] = ex
        }
        return Array(all.values)
    }
    func correctionCatalog() async throws -> [Exercise] { try await exerciseRepo.catalog() }
    func correctionMachines(_ id: UUID) async throws -> [Machine] {
        let options = try await machineRepo?.machines(forExercise: id) ?? []
        machinesByExercise[id] = options
        return options
    }

    func receiptMachineName(_ set: SessionSet) -> String? {
        guard let id = set.machineID else { return nil }
        return machinesByExercise[set.exerciseID]?.first { $0.id == id }?.name ?? recordedMachineNames[id]
    }

    func jump(toExerciseIndex exIdx: Int) {
        let idxs = exerciseSteps(steps)[exIdx] ?? []
        let target = idxs.first { !doneSteps.contains($0) } ?? idxs.first ?? stepIdx
        move(to: target)
    }

    private func move(to target: Int) {
        cancelRest()
        stepIdx = target
        phase = .active
        activeSheet = nil
        reloadSuggestion()
        persist()
    }

    func swap(exerciseIndex exIdx: Int, to alt: Exercise, variationID: Variation.ID? = nil) {
        let exerciseChanged = displayedExercise(forExercise: exIdx).id != alt.id
        let allowedMachines = allowsMachineTagging(forExercise: exIdx)
        swaps[exIdx] = ExerciseSelection(exercise: alt,
                                         variationID: variationID ?? alt.defaultVariationID)
        if exerciseChanged || allowedMachines != allowsMachineTagging(forExercise: exIdx) {
            machineSelections.removeValue(forKey: exIdx)
            conventionOverrides.removeValue(forKey: exIdx)
        }
        activeSheet = nil
        reloadSuggestion()   // the displayed exercise (and its history) changed
        persist()
    }

    /// Swap to a catalog exercise chosen in the picker. Resolves the id against the
    /// loaded catalog; an unknown id is a no-op (the row came from that catalog).
    func swap(exerciseIndex exIdx: Int, toCatalogID id: Exercise.ID, variationID: Variation.ID? = nil) {
        guard let exercise = catalogByID[id] else { return }
        swap(exerciseIndex: exIdx, to: exercise, variationID: variationID)
    }

    /// The repository the exercise editor writes through, when one was injected.
    /// nil in the preview / unit-test wirings, which hides the create row.
    var editorRepository: (any ExerciseRepository)? { editorRepo }

    /// Load the full exercise catalog for the Swap picker, grouped by muscle. Lazy:
    /// the sheet calls this on first open. Errors surface inline with a retry.
    func loadCatalog() async {
        catalogLoading = true
        catalogError = nil
        do {
            catalog = Self.group(try await exerciseRepo.catalog())
        } catch {
            catalogError = "Couldn't load exercises."
        }
        catalogLoading = false
    }

    /// Group a flat catalog by muscle, preserving first-appearance order (mirrors
    /// the builder's picker grouping).
    private static func group(_ exercises: [Exercise]) -> [BuilderCatalogGroup] {
        var order: [String] = []
        var byMuscle: [String: [Exercise]] = [:]
        for ex in exercises {
            if !order.contains(ex.muscleGroup) { order.append(ex.muscleGroup) }
            byMuscle[ex.muscleGroup, default: []].append(ex)
        }
        return order.map { BuilderCatalogGroup(muscle: $0, exercises: byMuscle[$0] ?? []) }
    }

    /// All loaded catalog exercises by id, for resolving picker selections.
    private var catalogByID: [Exercise.ID: Exercise] {
        Dictionary(catalog.flatMap { $0.exercises }.map { ($0.id, $0) },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Recent history for a slot's displayed exercise, one group per prior
    /// session — the History sheet dates each row and tints rows per session
    /// from these bounds (BAK-310).
    func historyGroups(for exIdx: Int, limit: Int = 10) async -> [HistoricSetGroup] {
        let exerciseID = displayedExercise(forExercise: exIdx).id
        // The sheet's rows resolve machine tags to names (BAK-311).
        await ensureMachines(forExercise: exerciseID)
        return (try? await historyRepo.recentSetGroups(exerciseID: exerciseID, limit: limit)) ?? []
    }

    // MARK: - machines (BAK-311)

    /// Fetch-and-cache the machines for an exercise (archived included). One
    /// fetch per exercise per session; picker-sheet writes keep the cache in
    /// step through their own paths.
    private func ensureMachines(forExercise exerciseID: Exercise.ID) async {
        guard let machineRepo, machinesByExercise[exerciseID] == nil else { return }
        let generation = sessionGeneration
        do {
            let machines = try await machineRepo.machines(forExercise: exerciseID)
            guard generation == sessionGeneration, machinesByExercise[exerciseID] == nil else { return }
            machinesByExercise[exerciseID] = machines
        } catch {
            guard generation == sessionGeneration, !Task.isCancelled else { return }
            machineError = "Couldn’t load machines. You can keep logging or retry in the picker."
        }
    }

    func refreshMachines(forExercise exIdx: Int) async {
        guard allowsMachineTagging(forExercise: exIdx) else { return }
        let id = displayedExercise(forExercise: exIdx).id
        let generation = sessionGeneration
        let missing = machinesByExercise[id] == nil
        await ensureMachines(forExercise: id)
        guard generation == sessionGeneration, allowsMachineTagging(forExercise: exIdx),
              displayedExercise(forExercise: exIdx).id == id,
              machinesByExercise[id] != nil else { return }
        machineError = nil
        if missing {
            seedDefaultMachine(forSlot: exIdx)
            reloadSuggestion()
        }
    }

    func preferredMachine(forExercise exIdx: Int) -> Machine? {
        let options = machineOptions(forExercise: exIdx)
        return options.filter { $0.preferredAt != nil }.max {
            ($0.preferredAt!, $0.id.uuidString) < ($1.preferredAt!, $1.id.uuidString)
        } ?? options.first
    }

    private func seedDefaultMachine(forSlot exIdx: Int) {
        guard machineSelections[exIdx] == nil, let machine = preferredMachine(forExercise: exIdx) else { return }
        machineSelections[exIdx] = .some(machine.id)
        conventionOverrides[exIdx] = machine.convention
        persist()
    }

    func selectedMachine(for exIdx: Int) -> Machine? {
        let id = selectedMachineID(forExercise: exIdx)
        return machineOptions(forExercise: exIdx).first { $0.id == id }
    }

    func setup(for exIdx: Int) -> WorkoutSetup {
        WorkoutSetup(exerciseID: displayedExercise(forExercise: exIdx).id,
                     variationID: displayedVariationID(forExercise: exIdx),
                     machineID: selectedMachineID(forExercise: exIdx),
                     convention: selectedMachine(for: exIdx)?.convention ?? conventionOverrides[exIdx] ?? .total)
    }

    func setConvention(_ convention: LoadConvention, forExercise exIdx: Int) {
        machineSelections[exIdx] = .some(nil)
        conventionOverrides[exIdx] = convention
        reloadSuggestion()
        persist()
    }

    func lastSessionSets(_ groups: [HistoricSetGroup], forSlot exIdx: Int) -> [SessionSet] {
        setup(for: exIdx).latest(in: groups)?.sets ?? []
    }

    /// Active (non-archived) machines for a slot's displayed exercise — the
    /// picker's rows. Empty until `ensureMachines` has run for the exercise.
    func machineOptions(forExercise exIdx: Int) -> [Machine] {
        machineOptions(forExercise: exIdx, variationID: displayedVariationID(forExercise: exIdx))
    }

    func machineOptions(forExercise exIdx: Int, variationID: Variation.ID?) -> [Machine] {
        let exercise = displayedExercise(forExercise: exIdx)
        guard exercise.allowsMachineTagging(for: variationID) else { return [] }
        return (machinesByExercise[exercise.id] ?? [])
            .filter { $0.archivedAt == nil }
    }

    /// The machine the slot will stamp on logged sets (nil = untagged).
    func selectedMachineID(forExercise exIdx: Int) -> Machine.ID? {
        guard allowsMachineTagging(forExercise: exIdx) else { return nil }
        return machineSelections[exIdx] ?? nil
    }

    func selectedMachineName(forExercise exIdx: Int) -> String? {
        selectedMachineID(forExercise: exIdx).flatMap { machineName($0, forExercise: exIdx) }
    }

    /// Resolve a machine tag to its name, archived machines included (history
    /// rows outlive archiving). nil while machines haven't loaded or for an
    /// unknown id — callers render no tag.
    func machineName(_ id: Machine.ID, forExercise exIdx: Int) -> String? {
        machinesByExercise[displayedExercise(forExercise: exIdx).id]?
            .first { $0.id == id }?.name
    }

    /// Whether machine tagging is available at all: only when the host injected
    /// a repository. The chip is also the only management entry point, so it
    /// shows even while an exercise has zero machines defined.
    var supportsMachines: Bool { machineRepo != nil }

    func allowsMachineTagging(forExercise exIdx: Int) -> Bool {
        guard workout.exercises.indices.contains(exIdx) else { return false }
        return displayedExercise(forExercise: exIdx).allowsMachineTagging(for: displayedVariationID(forExercise: exIdx))
    }

    /// User picked a machine (or explicitly "no machine") in the picker sheet.
    /// Stored per-slot, like `swaps`; re-scopes the suggestion since weights
    /// only compare within one machine.
    func selectMachine(_ id: Machine.ID?, forExercise exIdx: Int) {
        guard id == nil || allowsMachineTagging(forExercise: exIdx) else { return }
        machineSelections[exIdx] = .some(id)
        if let machine = selectedMachine(for: exIdx) {
            conventionOverrides[exIdx] = machine.convention
        } else {
            conventionOverrides.removeValue(forKey: exIdx)
        }
        reloadSuggestion()
        persist()
    }

    /// Create a machine for the slot's displayed exercise and select it.
    /// Returns nil (state untouched) when the name is blank or the write
    /// fails; the sheet keeps its field so nothing typed is lost.
    @discardableResult
    func addMachine(named name: String, forExercise exIdx: Int) async -> Machine? {
        await saveSetup(Machine(exerciseID: displayedExercise(forExercise: exIdx).id, name: name),
                        forExercise: exIdx, select: true)
    }

    @discardableResult
    func saveSetup(_ draft: Machine, forExercise exIdx: Int, select: Bool) async -> Machine? {
        guard let machineRepo, allowsMachineTagging(forExercise: exIdx) else { return nil }
        var machine = draft
        machine.name = machine.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !machine.name.isEmpty else { return nil }
        let generation = sessionGeneration
        let revision = targetRevision
        await ensureMachines(forExercise: machine.exerciseID)
        guard generation == sessionGeneration, allowsMachineTagging(forExercise: exIdx) else { return nil }
        do {
            let saved = try await machineRepo.saveMachine(machine)
            guard generation == sessionGeneration else { return nil }
            var options = machinesByExercise[machine.exerciseID] ?? []
            if let i = options.firstIndex(where: { $0.id == saved.id }) { options[i] = saved }
            else { options.append(saved) }
            machinesByExercise[machine.exerciseID] = options
            guard workout.exercises.indices.contains(exIdx), displayedExercise(forExercise: exIdx).id == machine.exerciseID,
                  targetRevision == revision else { return saved }
            machineError = nil
            if select || selectedMachineID(forExercise: exIdx) == saved.id {
                selectMachine(saved.id, forExercise: exIdx)
            }
            return saved
        } catch {
            if generation == sessionGeneration { machineError = "Couldn’t save the machine. Your entry is ready to retry." }
            return nil
        }
    }

    func renameMachine(_ id: Machine.ID, to name: String, forExercise exIdx: Int) async {
        guard var machine = machineOptions(forExercise: exIdx).first(where: { $0.id == id }) else { return }
        machine.name = name
        await saveSetup(machine, forExercise: exIdx, select: false)
    }

    func preferMachine(_ id: Machine.ID, forExercise exIdx: Int) async {
        guard let machineRepo, allowsMachineTagging(forExercise: exIdx) else { return }
        let exerciseID = displayedExercise(forExercise: exIdx).id
        let generation = sessionGeneration
        do {
            try await machineRepo.prefer(id, for: exerciseID)
            let fresh = try await machineRepo.machines(forExercise: exerciseID)
            guard generation == sessionGeneration else { return }
            machinesByExercise[exerciseID] = fresh
            machineError = nil
        } catch {
            if generation == sessionGeneration { machineError = "Couldn’t update the preference. Please retry." }
        }
    }

    func tagHistorySet(_ set: SessionSet, in sessionID: UUID, with machine: Machine) async -> Bool {
        if receiptExercises.first(where: { $0.id == set.exerciseID })?.allowsMachineTagging(for: set.variationID) == false {
            return false
        }
        let generation = sessionGeneration
        do {
            try await historyRepo.tagUntaggedSet(set.id, sessionID: sessionID,
                                                 exerciseID: set.exerciseID, machine: machine)
            guard generation == sessionGeneration else { return false }
            historyRevision += 1
            lastWorkingWeights = lastWorkingWeights.filter { $0.key.exerciseID != set.exerciseID }
            reloadSuggestion()
            return true
        } catch {
            if generation == sessionGeneration { machineError = "Couldn’t tag that set. Reload history and retry." }
            return false
        }
    }

    /// Archive a machine. Any slot currently tagged with it drops to an
    /// explicit "no machine" (history keeps its tags — archived machines still
    /// resolve to a name).
    func archiveMachine(_ id: Machine.ID, forExercise exIdx: Int) async {
        guard let machineRepo else { return }
        let exID = displayedExercise(forExercise: exIdx).id
        let generation = sessionGeneration
        do { try await machineRepo.archiveMachine(id: id) }
        catch {
            if generation == sessionGeneration { machineError = "Couldn’t archive this machine. Please retry." }
            return
        }
        guard generation == sessionGeneration else { return }
        if let i = machinesByExercise[exID]?.firstIndex(where: { $0.id == id }) {
            machinesByExercise[exID]?[i].archivedAt = .now
        }
        for (slot, selection) in machineSelections where selection == id && displayedExercise(forExercise: slot).id == exID {
            machineSelections[slot] = .some(nil)
            conventionOverrides.removeValue(forKey: slot)
        }
        reloadSuggestion()
        persist()
    }

    /// Variations offered as History-sheet pills for a slot: the *displayed*
    /// (swapped-in, else planned) exercise's own variations, but only when
    /// there's a real choice (2+). A bare or single-variation exercise returns
    /// empty, so the sheet shows its history unfiltered — there's nothing to
    /// pick. The default pill is the workout-selected variation
    /// (`displayedVariationID(forExercise:)`), so the sheet opens on the history
    /// for the variation you're actually about to perform.
    func historyVariations(forExercise exIdx: Int) -> [Variation] {
        let variations = displayedExercise(forExercise: exIdx).variations
        return variations.count > 1 ? variations : []
    }

    /// Seed per-exercise PR baselines (best prior est-1RM) from history so the
    /// summary's PR count reflects real bests, not "everything is a PR". Called
    /// when the flow appears.
    func loadPRBaselines() async {
        var base: [Exercise.ID: Double] = [:]
        let generation = sessionGeneration
        let sourceRevision = historyRevision
        // Key by the displayed (swapped-in) exercise so a swapped slot's PR is judged
        // against that exercise's history, not the planned one (BAK-81). Re-run when
        // `swaps` changes.
        for idx in workout.exercises.indices {
            let id = displayedExercise(forExercise: idx).id
            let groups = (try? await historyRepo.recentSetGroups(exerciseID: id)) ?? []
            guard generation == sessionGeneration, !Task.isCancelled, displayedExercise(forExercise: idx).id == id else { return }
            let prior = groups.flatMap(\.sets)
            // PR baselines stay per-exercise, machine-agnostic (design doc) —
            // only the seed weight below is machine- and session-scoped.
            if let best = bestEpley(in: prior) { base[id] = best }
            await ensureMachines(forExercise: id)
            guard generation == sessionGeneration, !Task.isCancelled, displayedExercise(forExercise: idx).id == id else { return }
            seedDefaultMachine(forSlot: idx)
            let key = setup(for: idx)
            if let top = Self.topWorkingWeight(in: key.latest(in: groups)?.sets ?? []),
               sourceRevision == historyRevision, lastWorkingWeights[key] == nil { lastWorkingWeights[key] = top }
        }
        prBaseline = base
    }

    // MARK: - progression

    /// Pick the prior `SessionSet` that best represents "last time" for a given
    /// working-set slot: sort the working sets by their logged `order` and match
    /// positionally, else fall back to the heaviest working set in the slice.
    /// `history` must be a SINGLE prior session's sets (`lastSessionSets`) —
    /// `order` only sorts meaningfully within one session, and the top-set
    /// fallback on a multi-session slice would resurrect the historic max.
    /// `logSet` stamps `order` with the performed ordinal across the whole
    /// workout, so the stored value only means anything as a sort key — never
    /// compare it against a per-exercise index (BAK-207). Returns the chosen
    /// set in a single-element array shaped for `ProgressionInput`.
    /// Pure + internal so it can be unit-tested without async/history.
    func matchingLastSets(_ history: [SessionSet], setIndex: Int) -> [SessionSet] {
        let working = history.filter { $0.type == .working }
            .sorted { $0.order < $1.order }
        guard !working.isEmpty else { return [] }
        if working.indices.contains(setIndex) {
            return [working[setIndex]]
        }
        if let top = working.max(by: { $0.weight < $1.weight }) {
            return [top]
        }
        return []
    }

    /// Compute the suggestion for a step without touching state — pure given the
    /// fetched history. Returns `nil` for non-working sets or when the engine
    /// declines (no history).
    func suggestion(forStep step: WorkoutStep, history: [SessionSet]) -> ProgressionSuggestion? {
        let ex = workout.exercises[step.exIdx]
        guard step.setIdx < ex.sets.count else { return nil }
        let spec = ex.sets[step.setIdx]
        guard spec.type == .working else { return nil }  // suggestions are working-set only
        // Slot key = this set's position among the exercise's planned *working*
        // sets, to line up with `matchingLastSets`' positional read (a warmup
        // ahead of the working sets must not shift the slot — BAK-207).
        let workingSlot = ex.sets[..<step.setIdx].filter { $0.type == .working }.count
        let last = matchingLastSets(history, setIndex: workingSlot)
        guard let suggestion = suggestProgression(ProgressionInput(target: spec,
                                                   lastSets: last,
                                                   increment: progressionIncrement,
                                                   autoProgress: autoProgress,
                                                   unit: units)) else { return nil }
        guard let machine = selectedMachine(for: step.exIdx), !machine.stack.isEmpty,
              let old = last.first else { return suggestion }
        let increase = autoProgress && old.reps >= spec.reps
        let weight = increase ? machine.adjacent(to: old.weight, increasing: true, fallback: progressionIncrement)
                              : machine.selectable(old.weight)
        let explanation = increase && weight > old.weight ? "Hit target · next stack setting"
            : "Repeat the closest available stack setting"
        return ProgressionSuggestion(weight: weight, reps: suggestion.reps, rationale: explanation)
    }

    /// Fetch history for the step's exercise and cache the resulting suggestion.
    /// Kicked off by `reloadSuggestion()` on every step change (BAK-229).
    func loadSuggestion(forStepIndex i: Int) async {
        guard steps.indices.contains(i) else { currentSuggestion = nil; return }
        let step = steps[i]
        // History follows the swapped-in exercise (BAK-81); the set prescription
        // (reps/type) still comes from the planned slot in `suggestion(forStep:)`.
        let exID = displayedExercise(forExercise: step.exIdx).id
        let generation = sessionGeneration
        let revision = targetRevision
        let allowsMachines = allowsMachineTagging(forExercise: step.exIdx)
        if allowsMachines { await ensureMachines(forExercise: exID) }
        guard generation == sessionGeneration, targetRevision == revision, i == stepIdx, !Task.isCancelled else { return }
        if allowsMachines, machineRepo != nil, machinesByExercise[exID] == nil, machineSelections[step.exIdx] == nil {
            // On a cold offline start the preferred apparatus is unknown. Keep
            // the baseline editable without consulting an unrelated untagged log.
            historyUnavailable = true
            targetLoaded = true
            return
        }
        seedDefaultMachine(forSlot: step.exIdx)
        let key = setup(for: step.exIdx)
        if let latest = performedSets.last(where: { key.matches($0) && $0.type == .working }),
           correctedSetIDs.contains(latest.id), let next = suggestion(forStep: step, history: [latest]) {
            targetLoaded = true
            targetHistory = HistoricSetGroup(id: sessionID, date: startedAt, sets: [latest])
            currentSuggestion = ProgressionSuggestion(weight: next.weight, reps: next.reps,
                                                      rationale: "Based on your corrected set")
            return
        }
        do {
            let group = try await historyRepo.latestWorkingGroup(for: key)
            guard generation == sessionGeneration, targetRevision == revision, i == stepIdx,
                  !Task.isCancelled, setup(for: step.exIdx) == key else { return }
            targetLoaded = true
            targetHistory = group
            historyUnavailable = false
            let last = group?.sets ?? []
            lastWorkingWeights[key] = Self.topWorkingWeight(in: last)
            currentSuggestion = suggestion(forStep: step, history: last)
        } catch {
            guard generation == sessionGeneration, targetRevision == revision, !Task.isCancelled else { return }
            historyUnavailable = true
            targetLoaded = true
        }
    }

    /// The step (or its displayed exercise) changed: the old suggestion must
    /// never leak into the new step's seeds or a sync snapshot built in the
    /// same turn — `WatchSyncBridge.sync()` runs synchronously inside the
    /// step-change `onChange` — so clear it synchronously, then reload for the
    /// new step (BAK-229).
    private func reloadSuggestion() {
        targetRevision += 1
        watchTargetID = UUID()
        targetHistory = nil
        targetLoaded = false
        historyUnavailable = false
        currentSuggestion = nil
        suggestionTask?.cancel()
        let target = stepIdx   // capture now; loadSuggestion re-checks on landing
        suggestionTask = Task { await self.loadSuggestion(forStepIndex: target) }
    }

    /// Await the current step's suggestion (starting a load if none is in
    /// flight). Lets `ActiveSetView` seed its steppers after the async load
    /// completes without owning the suggestion lifecycle (BAK-229).
    func awaitSuggestion() async {
        if suggestionTask == nil {
            let index = stepIdx
            suggestionTask = Task { await self.loadSuggestion(forStepIndex: index) }
        }
        await suggestionTask?.value
    }

    // MARK: - derived UI state

    var currentStep: WorkoutStep { steps[stepIdx] }
    var nextStepIndex: Int? {
        guard let position = stepOrder.firstIndex(of: stepIdx) else { return nil }
        return stepOrder.dropFirst(position + 1).first { !doneSteps.contains($0) }
    }
    var restsAfterCurrentSet: Bool {
        guard let next = nextStep else { return false }
        let step = currentStep
        guard !step.rest, let group = workout.exercises[step.exIdx].supersetGroup else { return true }
        return step.setIdx != next.setIdx || group != workout.exercises[next.exIdx].supersetGroup
    }

    var nextStep: WorkoutStep? { nextStepIndex.map { steps[$0] } }
    var currentCues: [String] {
        let notes = displayedExercise(forExercise: currentStep.exIdx).notes ?? ""
        return Array(notes.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(2))
    }
    var isStartingExercise: Bool {
        let exerciseID = displayedExercise(forExercise: currentStep.exIdx).id
        return !loggedSets.contains { steps[$0.key].exIdx == currentStep.exIdx && $0.value.exerciseID == exerciseID }
    }
    private var currentExercise: WorkoutExercise { workout.exercises[currentStep.exIdx] }
    private var currentSet: SetSpec? {
        let ex = currentExercise
        return currentStep.setIdx < ex.sets.count ? ex.sets[currentStep.setIdx] : nil
    }

    /// The exercise currently shown for a slot — the swapped-in one if swapped,
    /// else the planned exercise. Seeds the swap picker (its muscle group filter)
    /// and self-dimming (its id).
    func displayedExercise(forExercise exIdx: Int) -> Exercise {
        swaps[exIdx]?.exercise ?? workout.exercises[exIdx].exercise
    }

    /// The variation currently shown/logged for a slot — the override's variation
    /// if swapped, else the planned position or the exercise's explicit default.
    func displayedVariationID(forExercise exIdx: Int) -> Variation.ID? {
        // A swap with a nil variation must NOT fall through to the planned
        // variation, so check presence of the override explicitly (not `??`).
        if let sel = swaps[exIdx] { return sel.variationID }
        let slot = workout.exercises[exIdx]
        return slot.variationID ?? slot.exercise.defaultVariationID
    }

    /// The display name of the resolved variation, or nil if the resolved
    /// exercise has no matching variation.
    func displayedVariationName(forExercise exIdx: Int) -> String? {
        let ex = displayedExercise(forExercise: exIdx)
        let vid = displayedVariationID(forExercise: exIdx)
        return ex.variations.first { $0.id == vid }?.name
    }

    func displayName(forExercise exIdx: Int) -> String {
        displayedExercise(forExercise: exIdx).name
    }

    func isSwapped(_ exIdx: Int) -> Bool { swaps[exIdx] != nil }

    /// True only when the swapped-in selection is a *different exercise* than planned
    /// (not a variation-only change). Drives the "SWAPPED" eyebrow so a variation swap
    /// doesn't read as a full exercise swap (BAK-81).
    func isExerciseSwapped(_ exIdx: Int) -> Bool {
        guard let sel = swaps[exIdx] else { return false }
        return sel.exercise.id != workout.exercises[exIdx].exercise.id
    }

    /// Delegates to the shared `SetTypeLabel` so the in-app hero and the Live
    /// Activity render identical labels from one source of truth.
    func setTypeLabel(_ type: SetType) -> String { SetTypeLabel.text(for: type) }

    var logButtonLabel: String {
        if nextStepIndex == nil { return "Finish workout" }
        if !restsAfterCurrentSet, let label = nextStep?.ssLabel(in: workout) {
            return "Log → \(label)"
        }
        return "Log set"
    }

    /// Stepper seeds (kg) — prefer the loaded progression suggestion, else the
    /// set's planned weight target, else the exercise's last logged working
    /// weight (see `plannedWeight(forStepIndex:)` for the full order — BAK-235).
    var seedReps: Int { currentSuggestion?.reps ?? (currentSet?.reps ?? 0) }
    var seedWeight: Double { plannedWeight(forStepIndex: stepIdx) }

    /// Weight seed (kg) for an arbitrary step index — generalises `seedWeight`
    /// (current step only) so the Live Activity projection can read the next step too.
    /// Preference order: the loaded suggestion (current step) → the slot's planned
    /// weight target (`SetSpec.weight`, BAK-235) → a working set already logged this
    /// session → the cached history weight → 0 for a never-logged exercise. Never the
    /// `ActiveWorkoutSample` table, which wrote fictitious weights into real history
    /// (BAK-185). The planned target only applies to the prescribed movement and
    /// variation. A temporary swap back to the original selection can use it again.
    func plannedWeight(forStepIndex i: Int) -> Double {
        guard steps.indices.contains(i) else { return 0 }
        if i == stepIdx, let suggested = currentSuggestion?.weight { return suggested }
        let step = steps[i]
        let key = setup(for: step.exIdx)
        let planned = workout.exercises[step.exIdx]
        let plannedVariation = planned.variationID ?? planned.exercise.defaultVariationID
        if key.exerciseID == planned.exercise.id, key.variationID == plannedVariation,
           key.machineID == nil, key.convention == .total,
           (!allowsMachineTagging(forExercise: step.exIdx) || machineRepo == nil ||
            machinesByExercise[key.exerciseID]?.allSatisfy { $0.archivedAt != nil } == true) {
            if step.setIdx < planned.sets.count, let target = planned.sets[step.setIdx].weight, target > 0 {
                return target
            }
        }
        let inSession = loggedSets.values
            .filter { key.matches($0) && $0.type == .working && $0.weight > 0 }
            .max { $0.order < $1.order }?
            .weight
        let seed = inSession ?? lastWorkingWeights[key] ?? 0
        return selectedMachine(for: step.exIdx)?.selectable(seed) ?? seed
    }

    /// The heaviest working weight in a recent-history slice, or nil when nothing
    /// working has been logged (mirrors `matchingLastSets`' top-set fallback).
    private static func topWorkingWeight(in history: [SessionSet]) -> Double? {
        history.lazy.filter { $0.type == .working && $0.weight > 0 }.map(\.weight).max()
    }

    // MARK: - summary

    var summary: SessionSummary {
        let logged = Array(loggedSets.values)
        // Canonical volume (working/amrap only — warmup & dropset & failure excluded),
        // matching Stats/History so totals agree app-wide.
        let volume = logged.reduce(0) { $0 + WorkoutAnalytics.setVolume($1) }
        let elapsed = Int((pendingSession?.endedAt ?? .now).timeIntervalSince(startedAt) / 60)
        let byExercise = Dictionary(grouping: logged, by: \.exerciseID)
        let prs = byExercise.reduce(into: 0) { count, pair in
            // No baseline means no prior history for this exercise — a
            // first-time movement can't set a "record", so skip it rather than
            // defaulting the baseline to 0 and counting every logged set as a
            // PR (BAK-234). A real baseline of 0 (prior bodyweight-only work)
            // still counts weighted progress.
            guard let best = bestEpley(in: pair.value),
                  let baseline = prBaseline[pair.key] else { return }
            if best > baseline { count += 1 }
        }
        return SessionSummary(totalVolume: volume,
                              elapsedMinutes: elapsed,
                              completedSets: doneSteps.count,
                              totalSets: steps.count,
                              prCount: prs)
    }

    /// One receipt row per performed set, including repeated visits to a movement.
    struct LogRow: Identifiable {
        let id: Int; let name: String; let summaryLine: String; let volume: Double; let isPR: Bool
    }

    var logRows: [LogRow] {
        var rows: [LogRow] = []
        var usedIDs = Set<Int>()
        let exercises = Dictionary(receiptExercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (slot, set) in loggedSets.sorted(by: { $0.value.order < $1.value.order }) {
            let exerciseIndex = steps[slot].exIdx
            let id = usedIDs.insert(exerciseIndex).inserted ? exerciseIndex : workout.exercises.count + slot
            let exercise = exercises[set.exerciseID]
            let performance = set.performanceLabel(units: units, exercise: exercise, machineName: receiptMachineName(set))
            let line = set.type == .failure
                ? (set.reps == 0 && set.partialReps == nil ? "To failure" : "To failure · " + performance)
                : performance
            let pr = prBaseline[set.exerciseID].map { (bestEpley(in: [set]) ?? 0) > $0 } ?? false
            rows.append(LogRow(id: id, name: exercise?.name ?? "Exercise",
                               summaryLine: line, volume: WorkoutAnalytics.setVolume(set), isPR: pr))
        }
        return rows
    }

    #if DEBUG
    func markDoneForTest(_ idx: Int) { doneSteps.insert(idx) }
    #endif
}
