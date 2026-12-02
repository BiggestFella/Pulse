import XCTest
@testable import Pulse

// Main-actor bound because `ActiveWorkoutModel` is `@MainActor` (BAK-208) —
// the pattern the Live Activity / watch-sync suites already follow.
@MainActor
final class ActiveWorkoutModelTests: XCTestCase {

    private struct SaveFailed: Error {}

    private func makeModel(writer: MockSessionWriter = MockSessionWriter()) -> ActiveWorkoutModel {
        ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: MockHistoryRepository(),
            sessionWriter: writer
        )
    }
    private func started() -> ActiveWorkoutModel {
        let m = makeModel(); m.startWorkout(ActiveWorkoutSample.workout); return m
    }
    private func started(writer: MockSessionWriter) -> ActiveWorkoutModel {
        let m = makeModel(writer: writer); m.startWorkout(ActiveWorkoutSample.workout); return m
    }

    // BAK-44 — `autoProgress` is settable after init (AppShell applies the user's
    // persisted setting once async settings load) and is honored per-step: on →
    // +increment after hitting target; off → repeat last.
    func testAutoProgressIsSettableAfterInitAndHonored() throws {
        let m = started()
        let workout = ActiveWorkoutSample.workout
        let step = try XCTUnwrap(m.steps.first {
            workout.exercises[$0.exIdx].sets[$0.setIdx].type == .working
        })
        let target = workout.exercises[step.exIdx].sets[step.setIdx]
        // `order` is a realistic global step index (what `logSet` writes), not a
        // per-exercise value — matching is positional (BAK-207).
        let history = [SessionSet(exerciseID: UUID(), order: 9,
                                  reps: target.reps, weight: 60, type: .working)]

        m.autoProgress = true
        let on = try XCTUnwrap(m.suggestion(forStep: step, history: history))
        XCTAssertEqual(on.weight, 62.5, accuracy: 0.001)   // hit target → +2.5

        m.autoProgress = false
        let off = try XCTUnwrap(m.suggestion(forStep: step, history: history))
        XCTAssertEqual(off.weight, 60, accuracy: 0.001)    // off → repeat last
    }

    // AC1
    func testStartWorkoutResetsState() {
        let m = makeModel()
        m.startWorkout(ActiveWorkoutSample.workout)
        XCTAssertEqual(m.phase, .pre)
        XCTAssertEqual(m.stepIdx, 0)
        XCTAssertTrue(m.doneSteps.isEmpty)
        XCTAssertTrue(m.swaps.isEmpty)
        XCTAssertEqual(m.steps, buildSteps(ActiveWorkoutSample.workout))
    }

    // BAK-220 — starting a workout with no exercises is a no-op: the takeover
    // never engages, so `currentStep` (which force-indexes `steps`) is never
    // reachable from the Today hero / Plan tab / widget deep-link entry points.
    func testStartWorkoutWithNoExercisesIsNoOp() {
        let m = makeModel()
        m.startWorkout(Workout(name: "Empty", order: 0, exercises: []))
        XCTAssertFalse(m.isActive)
        XCTAssertEqual(m.phase, .pre)
        XCTAssertTrue(m.steps.isEmpty)
    }

    // BAK-220 — exercises whose set lists are all empty build no steps; same no-op.
    func testStartWorkoutWithSetlessExercisesIsNoOp() {
        let m = makeModel()
        let w = Workout(name: "Setless", order: 0, exercises: [
            WorkoutExercise(exercise: ActiveWorkoutSample.bench, variationID: nil,
                            supersetGroup: nil, sets: []),
        ])
        m.startWorkout(w)
        XCTAssertFalse(m.isActive)
        XCTAssertTrue(m.steps.isEmpty)
    }

    // AC2
    func testBeginSetsMovesPreToActiveKeepingStepIdx() {
        let m = started()
        m.beginSets()
        XCTAssertEqual(m.phase, .active)
        XCTAssertEqual(m.stepIdx, 0)
    }

    // BAK-36 — logSet captures an optional RIR; default path stays nil.
    func testLogSetCapturesRIRWhenProvided() {
        let m = started(); m.beginSets()
        m.logSet(reps: 8, weight: 100, rir: 1)
        XCTAssertEqual(m.loggedSets[0]?.rir, 1)
    }

    func testLogSetDefaultsRIRToNil() {
        let m = started(); m.beginSets()
        m.logSet(reps: 8, weight: 100)   // fast path — no rir argument
        XCTAssertNil(m.loggedSets[0]?.rir)
    }

    // AC4 — non-superset set logs → rest, idempotent
    func testLogNonSupersetGoesToRestIdempotently() {
        let m = started(); m.beginSets()           // step 0 = bench warmup, rest == true
        m.logSet(reps: 15, weight: 40)
        XCTAssertEqual(m.phase, .rest)
        XCTAssertEqual(m.stepIdx, 0)
        XCTAssertEqual(m.doneSteps, [0])
        m.logSet(reps: 15, weight: 40)             // logging twice does not duplicate
        XCTAssertEqual(m.doneSteps.count, 1)
    }

    // AC5 — mid-superset set advances without rest
    func testLogMidSupersetAdvancesNoRest() {
        let m = started(); m.beginSets()
        m.jump(toExerciseIndex: 2)                 // first superset step (tri cable)
        let step = m.currentStep
        XCTAssertEqual(step.rest, false)           // first member of round → no rest
        m.logSet(reps: 12, weight: 25)
        XCTAssertEqual(m.phase, .active)
        XCTAssertTrue(m.stepIdx > 0)               // advanced
    }

    func testLogButtonLabelMidSupersetReadsPartner() {
        let m = started(); m.beginSets(); m.jump(toExerciseIndex: 2)
        XCTAssertEqual(m.logButtonLabel, "Log → 1B")
    }

    // AC6 — final step → summary, label "Finish workout"
    func testLogFinalStepGoesToSummary() {
        let m = started(); m.beginSets()
        m.jump(toExerciseIndex: 4)                 // pushup, single failure set = last step
        XCTAssertEqual(m.currentStep, m.steps.last)
        XCTAssertEqual(m.logButtonLabel, "Finish workout")
        m.logSet(reps: 0, weight: 0)
        XCTAssertEqual(m.phase, .summary)
    }

    // AC7 — rest auto-advance / afterRest
    func testAfterRestAdvancesAndClampsAtLast() {
        let m = started(); m.beginSets()
        m.logSet(reps: 15, weight: 40)             // → rest at step 0
        m.afterRest()
        XCTAssertEqual(m.phase, .active)
        XCTAssertEqual(m.stepIdx, 1)
        m.jump(toExerciseIndex: 4)
        m.afterRest()
        XCTAssertEqual(m.stepIdx, m.steps.count - 1) // clamped, not summary
        XCTAssertEqual(m.phase, .active)
    }

    // AC8 — rest adjust clamps at 0, no upper clamp
    func testAdjustRestClampsAtZeroNoUpperClamp() {
        let m = started(); m.beginSets()
        let base = Date(timeIntervalSince1970: 1_000)
        m.logSet(reps: 15, weight: 40, now: base)  // restEndsAt = base + 90
        m.adjustRest(30, now: base)
        XCTAssertEqual(m.remainingRest(now: base), 120, accuracy: 0.5)
        m.adjustRest(-1000, now: base)             // clamp at 0
        XCTAssertEqual(m.remainingRest(now: base), 0, accuracy: 0.5)
    }

    // AC9 — skip advances without logging
    func testSkipSetAdvancesWithoutMarkingDone() {
        let m = started(); m.beginSets()
        m.skipSet()
        XCTAssertEqual(m.stepIdx, 1)
        XCTAssertEqual(m.phase, .active)
        XCTAssertTrue(m.doneSteps.isEmpty)
    }

    // BAK-219 — Skip on the final set finishes into the summary (nothing left
    // to advance to); it must not clamp into a dead end, and the skipped set is
    // not marked done.
    func testSkipSetOnFinalSetLandsInSummary() {
        let m = started(); m.beginSets()
        m.jump(toExerciseIndex: 4)                 // pushup, single failure set = last step
        XCTAssertEqual(m.currentStep, m.steps.last)
        m.skipSet()
        XCTAssertEqual(m.phase, .summary)
        XCTAssertTrue(m.doneSteps.isEmpty)         // skipped, not logged
    }

    // AC10 — jump to first un-logged, fallback to first
    func testJumpLandsOnFirstUnloggedStepWithFallback() {
        let m = started(); m.beginSets()
        m.logSet(reps: 15, weight: 40)             // step 0 done
        m.jump(toExerciseIndex: 0)                 // bench steps [0,1,2,3]; first un-logged = 1
        XCTAssertEqual(m.stepIdx, 1)
        [0, 1, 2, 3].forEach { m.markDoneForTest($0) }
        m.jump(toExerciseIndex: 0)                 // all done → fall back to first (0)
        XCTAssertEqual(m.stepIdx, 0)
        XCTAssertEqual(m.phase, .active)
    }

    // AC11 — swap is session-only, does not mutate workout
    func testSwapWritesOverrideWithoutMutatingWorkout() {
        let m = started()
        let alt = Exercise(name: "Pec Deck", muscleGroup: "Chest", variations: [])
        m.swap(exerciseIndex: 0, to: alt)
        XCTAssertEqual(m.swaps[0]?.exercise, alt)
        XCTAssertEqual(m.displayName(forExercise: 0), "Pec Deck")
        XCTAssertEqual(m.workout.exercises[0].exercise.name, "Flat Machine Press") // untouched
    }

    // BAK-72 — a logged set is attributed to the overridden exercise + variation.
    func testLogSetAttributesToOverrideExerciseAndVariation() {
        let m = started()
        let v = Variation(name: "Horizontal", equipment: nil)
        let ex = Exercise(name: "Leg Press", muscleGroup: "Legs",
                          variations: [v], defaultVariationID: v.id)
        m.swap(exerciseIndex: 0, to: ex, variationID: v.id)
        m.logSet(reps: 10, weight: 100)
        XCTAssertEqual(m.loggedSets[0]?.exerciseID, ex.id)
        XCTAssertEqual(m.loggedSets[0]?.variationID, v.id)
    }

    // BAK-72 — with no override, attribution stays on the planned exercise.
    func testLogSetWithoutOverrideUsesPlannedExercise() {
        let m = started()
        let plannedID = m.workout.exercises[0].exercise.id
        let plannedVar = m.workout.exercises[0].variationID
        m.logSet(reps: 10, weight: 100)
        XCTAssertEqual(m.loggedSets[0]?.exerciseID, plannedID)
        XCTAssertEqual(m.loggedSets[0]?.variationID, plannedVar)
    }

    // BAK-72 — swap override carries a variation; display resolves it.
    func testVariationOverrideResolvesDisplayedVariation() {
        let m = started()
        let v1 = Variation(name: "45°", equipment: nil)
        let v2 = Variation(name: "Horizontal", equipment: nil)
        let legPress = Exercise(name: "Leg Press", muscleGroup: "Legs",
                                variations: [v1, v2], defaultVariationID: v1.id)
        m.swap(exerciseIndex: 0, to: legPress, variationID: v2.id)
        XCTAssertEqual(m.displayedExercise(forExercise: 0).id, legPress.id)
        XCTAssertEqual(m.displayedVariationID(forExercise: 0), v2.id)
        XCTAssertEqual(m.displayedVariationName(forExercise: 0), "Horizontal")
        XCTAssertTrue(m.isSwapped(0))
    }

    // BAK-72 — swapping without an explicit variation falls back to the
    // exercise's defaultVariationID.
    func testSwapDefaultsToExerciseDefaultVariation() {
        let m = started()
        let v1 = Variation(name: "A", equipment: nil)
        let v2 = Variation(name: "B", equipment: nil)
        let ex = Exercise(name: "X", muscleGroup: "Chest",
                          variations: [v1, v2], defaultVariationID: v1.id)
        m.swap(exerciseIndex: 0, to: ex)
        XCTAssertEqual(m.displayedVariationID(forExercise: 0), v1.id)
    }

    // BAK-72 — with no override, the displayed variation is the planned one.
    func testDisplayedVariationFallsBackToPlanned() {
        let m = started()
        let plannedVar = m.workout.exercises[0].variationID
        XCTAssertEqual(m.displayedVariationID(forExercise: 0), plannedVar)
    }

    // BAK-72 — a swap whose exercise has no variation reports nil, not the
    // planned variation (guards the explicit-presence check in displayedVariationID).
    func testSwapWithNoVariationReportsNilNotPlanned() {
        let m = started()
        XCTAssertNotNil(m.workout.exercises[0].variationID)   // precondition: planned slot has a variation
        let bare = Exercise(name: "Pec Deck", muscleGroup: "Chest", variations: [])
        m.swap(exerciseIndex: 0, to: bare)
        XCTAssertNil(m.displayedVariationID(forExercise: 0))
        XCTAssertNil(m.displayedVariationName(forExercise: 0))
    }

    // BAK-72 — changing only the variation (same exercise) logs the new variation
    // against that same exercise id.
    func testChangingOnlyVariationLogsNewVariationSameExercise() {
        let m = started()
        let v1 = Variation(name: "45°", equipment: nil)
        let v2 = Variation(name: "Horizontal", equipment: nil)
        let legPress = Exercise(name: "Leg Press", muscleGroup: "Legs",
                                variations: [v1, v2], defaultVariationID: v1.id)
        m.swap(exerciseIndex: 0, to: legPress, variationID: v1.id)   // swap to Leg Press @ 45°
        m.swap(exerciseIndex: 0, to: legPress, variationID: v2.id)   // change ONLY the variation
        m.logSet(reps: 12, weight: 200)
        XCTAssertEqual(m.displayedExercise(forExercise: 0).id, legPress.id)
        XCTAssertEqual(m.displayedVariationID(forExercise: 0), v2.id)
        XCTAssertEqual(m.loggedSets[0]?.exerciseID, legPress.id)
        XCTAssertEqual(m.loggedSets[0]?.variationID, v2.id)
    }

    // History-sheet pills list the displayed exercise's variations when
    // there's a real choice (2+); the default pill is the workout-selected one.
    func testHistoryVariationsListDisplayedExerciseVariations() {
        let m = started()
        let v1 = Variation(name: "45°", equipment: nil)
        let v2 = Variation(name: "Horizontal", equipment: nil)
        let legPress = Exercise(name: "Leg Press", muscleGroup: "Legs",
                                variations: [v1, v2], defaultVariationID: v1.id)
        m.swap(exerciseIndex: 0, to: legPress, variationID: v2.id)
        XCTAssertEqual(m.historyVariations(forExercise: 0).map(\.id), [v1.id, v2.id])
        // The sheet seeds its default pill from displayedVariationID — the
        // variation selected for the workout.
        XCTAssertEqual(m.displayedVariationID(forExercise: 0), v2.id)
    }

    // A bare or single-variation exercise offers no pills (nothing to
    // pick), so the sheet shows its history unfiltered.
    func testHistoryVariationsEmptyForSingleOrNoVariation() {
        let m = started()
        // Sample slot 0 (bench) carries a single variation; slot 1 (incline) none.
        XCTAssertEqual(m.workout.exercises[0].exercise.variations.count, 1)
        XCTAssertTrue(m.workout.exercises[1].exercise.variations.isEmpty)
        XCTAssertTrue(m.historyVariations(forExercise: 0).isEmpty)
        XCTAssertTrue(m.historyVariations(forExercise: 1).isEmpty)
    }

    // Pills follow a swap: swapping in a multi-variation exercise
    // surfaces that exercise's variations, not the planned slot's.
    func testHistoryVariationsFollowSwap() {
        let m = started()
        XCTAssertTrue(m.historyVariations(forExercise: 0).isEmpty)   // planned bench: 1 variation
        let v1 = Variation(name: "A", equipment: nil)
        let v2 = Variation(name: "B", equipment: nil)
        let alt = Exercise(name: "Cable Fly", muscleGroup: "Chest",
                           variations: [v1, v2], defaultVariationID: v1.id)
        m.swap(exerciseIndex: 0, to: alt, variationID: v1.id)
        XCTAssertEqual(m.historyVariations(forExercise: 0).map(\.name), ["A", "B"])
    }

    // Filtering a fetched slice keeps only the selected variation's sets; a nil
    // selection matches untagged (legacy / bare) sets. The pill filter lives in
    // `HistorySheetGrouping` since BAK-310 (see HistorySheetGroupingTests for
    // the session-grouping half).
    func testHistorySetsFilterByVariation() {
        let a = UUID(), b = UUID()
        let ex = UUID()
        let group = HistoricSetGroup(id: UUID(), date: .now, sets: [
            SessionSet(exerciseID: ex, variationID: a, order: 0, reps: 10, weight: 40, type: .working),
            SessionSet(exerciseID: ex, variationID: b, order: 1, reps: 8,  weight: 50, type: .working),
            SessionSet(exerciseID: ex, variationID: a, order: 2, reps: 6,  weight: 55, type: .working),
            SessionSet(exerciseID: ex, variationID: nil, order: 3, reps: 12, weight: 30, type: .working),
        ])
        func orders(_ v: UUID?) -> [Int] {
            HistorySheetGrouping.sections([group], forVariation: v, filtered: true)
                .flatMap { $0.sets.map(\.order) }
        }
        XCTAssertEqual(orders(a), [0, 2])
        XCTAssertEqual(orders(b), [1])
        XCTAssertEqual(orders(nil), [3])
    }

    // AC13 — set-type labels cover all five
    func testSetTypeLabelMapCoversAllFiveCases() {
        let m = makeModel()
        for type in SetType.allCases {
            XCTAssertFalse(m.setTypeLabel(type).isEmpty)
        }
        XCTAssertEqual(m.setTypeLabel(.dropset), "DROP SET")
        XCTAssertEqual(m.setTypeLabel(.working), "WORKING")
    }

    // AC16 — summary derived from logged sets, empty-safe
    func testSummaryDerivesVolumeSetsAndIsEmptySafe() {
        let m = started(); m.beginSets()
        XCTAssertEqual(m.summary.totalVolume, 0)
        XCTAssertEqual(m.summary.completedSets, 0)
        XCTAssertEqual(m.summary.totalSets, m.steps.count)
        XCTAssertEqual(m.summary.prCount, 0)
        // Log two WORKING sets — skip the bench warmup at step 0 so volume counts
        // both (warmups are excluded from volume).
        m.skipSet()                                // step 0 (warmup) → step 1
        m.logSet(reps: 12, weight: 100)            // step 1 working → rest
        m.afterRest()                              // → step 2
        m.logSet(reps: 10, weight: 110)            // step 2 working
        XCTAssertEqual(m.summary.completedSets, 2)
        XCTAssertEqual(m.summary.totalVolume, 12 * 100 + 10 * 110, accuracy: 0.5)
    }

    // AC17 — endWorkout clears session
    func testEndWorkoutClearsSession() {
        let m = started(); m.beginSets()
        m.endWorkout()
        XCTAssertFalse(m.isActive)
    }

    // afterRest is idempotent — a stray timer tick after leaving rest is a no-op.
    func testAfterRestIsIdempotentAcrossStrayTicks() {
        let m = started(); m.beginSets()
        m.logSet(reps: 15, weight: 40)   // → rest at step 0
        XCTAssertEqual(m.phase, .rest)
        m.afterRest()                    // rest → active, advance to step 1
        XCTAssertEqual(m.stepIdx, 1)
        m.afterRest()                    // stray tick while already active → no-op
        XCTAssertEqual(m.stepIdx, 1)
        XCTAssertEqual(m.phase, .active)
    }

    // MARK: - BAK-30: failure/AMRAP sets record actual reps + weight

    // A to-failure set with real reps logged shows the actual work, not just "To failure".
    func testFailureSetLogsActualRepsAndWeightInLogRows() {
        let m = started(); m.beginSets()
        m.jump(toExerciseIndex: 4)                 // pushup, single failure set
        XCTAssertEqual(m.currentStep.exIdx, 4)
        m.logSet(reps: 8, weight: 60)              // entered actual reps + weight
        let row = m.logRows.first { $0.id == 4 }
        XCTAssertNotNil(row)
        XCTAssertTrue(row!.summaryLine.contains("8"), "expected logged reps in: \(row!.summaryLine)")
        XCTAssertTrue(row!.summaryLine.contains("60 kg"), "expected logged weight in: \(row!.summaryLine)")
        XCTAssertTrue(row!.summaryLine.contains("To failure"), "set type still legible: \(row!.summaryLine)")
    }

    // A failure set with nothing entered still reads "To failure" (no "0 @ 0 kg").
    func testFailureSetWithNoRepsStillReadsToFailure() {
        let m = started(); m.beginSets()
        m.jump(toExerciseIndex: 4)
        m.logSet(reps: 0, weight: 0)
        let row = m.logRows.first { $0.id == 4 }
        XCTAssertEqual(row?.summaryLine, "To failure")
    }

    // MARK: - BAK-31: finished workout persists; saves surface success/failure

    func testFinishAndSaveSuccessMarksSavedAndTearsDown() async {
        let writer = MockSessionWriter()
        let m = started(writer: writer); m.beginSets()
        m.logSet(reps: 12, weight: 100)
        await m.finishAndSave()
        XCTAssertEqual(m.saveState, .saved)
        XCTAssertFalse(m.isActive)                 // teardown only on success
        XCTAssertEqual(writer.saved.count, 1)
    }

    func testFinishAndSaveFailureSurfacesErrorAndKeepsSession() async {
        let writer = MockSessionWriter(); writer.failAlways = SaveFailed()
        let m = started(writer: writer); m.beginSets()
        m.logSet(reps: 12, weight: 100)
        await m.finishAndSave()
        if case .failed = m.saveState {} else { XCTFail("expected .failed, got \(m.saveState)") }
        XCTAssertTrue(m.isActive)                  // workout NOT silently dropped
        XCTAssertTrue(writer.saved.isEmpty)
    }

    func testRetrySaveSucceedsAfterTransientFailure() async {
        let writer = MockSessionWriter(); writer.failOnce = SaveFailed()
        let m = started(writer: writer); m.beginSets()
        m.logSet(reps: 12, weight: 100)
        await m.finishAndSave()                     // first attempt throws
        if case .failed = m.saveState {} else { XCTFail("expected .failed, got \(m.saveState)") }
        await m.retrySave()                         // second attempt succeeds
        XCTAssertEqual(m.saveState, .saved)
        XCTAssertFalse(m.isActive)
        XCTAssertEqual(writer.saved.count, 1)
        XCTAssertEqual(writer.attempts, 2)
    }

    // MARK: - BAK-32: offline finish buffers + surfaces a calm pending-sync state

    // An offline (URLError) save means the writer has buffered the session
    // on-device, so the model finishes calmly as .pendingSync and keeps the
    // summary up (Done tears it down) rather than blocking on .failed.
    func testOfflineFinishSurfacesPendingSyncAndKeepsSummary() async {
        let writer = MockSessionWriter(); writer.failAlways = URLError(.notConnectedToInternet)
        let m = started(writer: writer); m.beginSets()
        m.logSet(reps: 12, weight: 100)
        await m.finishAndSave()
        XCTAssertEqual(m.saveState, .pendingSync)
        XCTAssertTrue(m.isActive)                  // summary stays up to show the note
        m.endWorkout()                             // Done button
        XCTAssertFalse(m.isActive)
    }

    // A non-connectivity error is a hard failure: keep the blocking BAK-31 UI.
    func testHardFailureStillBlocksWithRetry() async {
        let writer = MockSessionWriter(); writer.failAlways = NSError(domain: "server", code: 500)
        let m = started(writer: writer); m.beginSets()
        m.logSet(reps: 12, weight: 100)
        await m.finishAndSave()
        if case .failed = m.saveState {} else { XCTFail("expected .failed, got \(m.saveState)") }
        XCTAssertTrue(m.isActive)
    }

    // PR count consults the history baseline (not trivially "everything is a PR").
    func testPRCountUsesHistoryBaseline() async {
        let m = started(); m.beginSets()
        await m.loadPRBaselines()        // mock history best est-1RM ≈ 76 kg
        m.skipSet()                      // skip bench warmup (step 0) → step 1 (working)
        m.logSet(reps: 1, weight: 10)    // est-1RM 10 ≪ baseline → not a PR
        XCTAssertEqual(m.summary.prCount, 0)
    }

    // BAK-234 — a first-time exercise (no history at all) must NOT count as a
    // PR: "no baseline" is not "baseline 0", so the summary stat and the log
    // row badge both skip it instead of treating any logged set as a record.
    func testFirstTimeExerciseDoesNotCountAsPR() async {
        let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                   historyRepo: EmptyHistoryRepository(),
                                   sessionWriter: MockSessionWriter())
        m.startWorkout(ActiveWorkoutSample.workout)
        await m.loadPRBaselines()        // nothing logged before → no baselines
        m.beginSets()
        m.skipSet()                      // warmup → step 1 (bench working)
        m.logSet(reps: 12, weight: 100)  // real work, but no history to beat
        XCTAssertEqual(m.summary.prCount, 0)
        XCTAssertEqual(m.logRows.first { $0.id == 0 }?.isPR, false)
    }

    // BAK-234 (control) — with real history, beating the baseline still counts.
    func testBeatingHistoryBaselineStillCountsAsPR() async {
        let m = started()                // MockHistoryRepository baseline ≈ 76 kg e1RM
        await m.loadPRBaselines()
        m.beginSets()
        m.skipSet()                      // warmup → step 1 (bench working)
        m.logSet(reps: 10, weight: 100)  // e1RM ≈ 133 > 76 → PR
        XCTAssertEqual(m.summary.prCount, 1)
        XCTAssertEqual(m.logRows.first { $0.id == 0 }?.isPR, true)
    }

    // Spec AC6 — progressionSuggestion(forStep:) bumps by increment after a session
    // that met targets (via a history mock).
    func testProgressionSuggestionBumpsAfterMetTarget() async throws {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: MetTargetHistoryRepository(),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
        m.skipSet() // step 0 is bench warmup → step 1 (working, target 12 reps)
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        let s = try XCTUnwrap(m.currentSuggestion)
        XCTAssertEqual(s.weight, 62.5, accuracy: 0.001) // 60 + 2.5
        XCTAssertEqual(s.reps, 12)
        // Spec AC7 — seeds reflect the suggestion when present.
        XCTAssertEqual(m.seedWeight, 62.5, accuracy: 0.001)
        XCTAssertEqual(m.seedReps, 12)
    }

    /// Two prior sessions: the newest is lighter than an older one, and its
    /// `order` values sort AFTER the older session's (production stamps the
    /// workout-wide step index, so this happens whenever the exercise moved
    /// later in the workout). Flattening the slice used to interleave the old
    /// session into the positional match and let the top-set fallback pick the
    /// historic max.
    private struct TwoSessionHistoryRepository: HistoryRepository {
        func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
            [HistoricSetGroup(
                id: UUID(), date: Date.now.addingTimeInterval(-2 * 86_400),
                sets: [SessionSet(exerciseID: exerciseID, variationID: ActiveWorkoutSample.bench.variations.first?.id, order: 5, reps: 12, weight: 60,
                                  type: .working)]),
             HistoricSetGroup(
                id: UUID(), date: Date.now.addingTimeInterval(-16 * 86_400),
                sets: [SessionSet(exerciseID: exerciseID, variationID: ActiveWorkoutSample.bench.variations.first?.id, order: 2, reps: 12, weight: 100,
                                  type: .working),
                       SessionSet(exerciseID: exerciseID, variationID: ActiveWorkoutSample.bench.variations.first?.id, order: 3, reps: 10, weight: 90,
                                  type: .working)])]
        }
    }

    // "Last time" is the most recent session ONLY: progression builds on the 60 kg
    // the user actually lifted last session (12 reps ≥ target → 62.5), never on the
    // heavier sets of an older session (100 kg + 2.5 was the old, broken read).
    func testSuggestionDerivesFromMostRecentSessionOnly() async throws {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: TwoSessionHistoryRepository(),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
        m.skipSet() // warmup → step 1 (bench working slot 0, target 12)
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        let s = try XCTUnwrap(m.currentSuggestion)
        XCTAssertEqual(s.weight, 62.5, accuracy: 0.001,
                       "must progress from last session's 60, not an older session's 100")
        // The seed-weight cache reads the same single session: its top is 60.
        XCTAssertEqual(m.seedWeight, 62.5, accuracy: 0.001)
    }

    // The top-set fallback (planned slot has more working sets than last session)
    // also stays inside the last session — never the multi-session max.
    func testSlotFallbackUsesLastSessionTopSetNotHistoricMax() throws {
        let m = started()
        let lastSession = m.lastSessionSets(
            [HistoricSetGroup(id: UUID(), date: .now.addingTimeInterval(-86_400),
                              sets: [SessionSet(exerciseID: ActiveWorkoutSample.bench.id, variationID: ActiveWorkoutSample.bench.variations.first?.id,
                                                order: 5, reps: 12, weight: 60, type: .working)]),
             HistoricSetGroup(id: UUID(), date: .now.addingTimeInterval(-8 * 86_400),
                              sets: [SessionSet(exerciseID: ActiveWorkoutSample.bench.id, variationID: ActiveWorkoutSample.bench.variations.first?.id,
                                                order: 2, reps: 8, weight: 100, type: .working)])],
            forSlot: 0)
        XCTAssertEqual(lastSession.map(\.weight), [60])
        // Slot index 2 has no positional match in a one-set session → falls back
        // to that session's top set, not the 100 kg of the week before.
        let matched = m.matchingLastSets(lastSession, setIndex: 2)
        XCTAssertEqual(matched.map(\.weight), [60])
    }

    // Spec AC7 — no history → no suggestion → reps seed from the SetSpec; the weight
    // seeds 0 for a never-logged exercise, never the sample table (BAK-185).
    func testNoSuggestionNoHistorySeedsSpecRepsAndZeroWeight() async {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: EmptyHistoryRepository(),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
        m.skipSet() // → step 1 (bench working, 12 reps)
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        XCTAssertNil(m.currentSuggestion)
        XCTAssertEqual(m.seedWeight, 0, accuracy: 0.001)    // never logged → 0
        XCTAssertEqual(m.seedReps, 12)                      // SetSpec.reps
    }

    // BAK-185 — a step with no suggestion (warmup) seeds the weight from the
    // exercise's last logged working weight in history, never the sample table.
    // "Last" means the most recent session's top set (60), not the heaviest set
    // anywhere in the recent slice (the older session's 62.5).
    func testWeightSeedFallsBackToLastSessionTopWorkingWeight() async {
        let m = makeModel()  // MockHistoryRepository: newest session 55/60, older 62.5
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets() // step 0 = warmup
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        XCTAssertNil(m.currentSuggestion)                 // warmups get no suggestion
        XCTAssertEqual(m.seedWeight, 60, accuracy: 0.001) // last session's top working weight
    }

    // BAK-185 — with no history at all, a working set already logged this session
    // seeds the later sets of the same exercise.
    func testWeightSeedFallsBackToSetLoggedThisSession() {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: EmptyHistoryRepository(),
            sessionWriter: MockSessionWriter())
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
        m.skipSet()                       // warmup → step 1 (bench working)
        m.logSet(reps: 12, weight: 100)   // → rest
        m.afterRest()                     // → step 2 (bench working)
        XCTAssertEqual(m.seedWeight, 100, accuracy: 0.001)
    }

    // BAK-185 — plannedWeight(forStepIndex:) (the Live Activity projection) reads
    // the same history cache, seeded by loadPRBaselines for every exercise, and
    // startWorkout clears it for the next session.
    func testPlannedWeightUsesHistoryCacheAndResetsOnStart() async throws {
        let m = started()                 // MockHistoryRepository (last session top 60)
        await m.loadPRBaselines()
        let inclineStep = try XCTUnwrap(m.steps.firstIndex { $0.exIdx == 1 })
        XCTAssertEqual(m.plannedWeight(forStepIndex: inclineStep), 60, accuracy: 0.001)
        m.startWorkout(ActiveWorkoutSample.workout)   // fresh session → cache cleared
        XCTAssertEqual(m.plannedWeight(forStepIndex: inclineStep), 0, accuracy: 0.001)
    }

    // MARK: BAK-235 — planned weight targets (SetSpec.weight)

    /// One-exercise workout whose sets carry the given planned targets (kg).
    private func plannedWorkout(_ sets: [SetSpec]) -> Workout {
        Workout(name: "Planned", order: 0, exercises: [
            WorkoutExercise(exercise: ActiveWorkoutSample.bench, variationID: nil,
                            supersetGroup: nil, sets: sets),
        ])
    }

    // BAK-235 — with no suggestion (warmups get none), the slot's planned target
    // beats the exercise's history weight (MockHistoryRepository last session top 60).
    func testPlannedTargetBeatsHistoryWeight() async {
        let m = makeModel()
        m.startWorkout(plannedWorkout([SetSpec(reps: 15, rir: 3, type: .warmup, weight: 40),
                                       SetSpec(reps: 12, rir: 2, type: .working)]))
        m.beginSets()
        await m.loadSuggestion(forStepIndex: m.stepIdx)   // caches history (60), no suggestion
        XCTAssertNil(m.currentSuggestion)
        XCTAssertEqual(m.seedWeight, 40, accuracy: 0.001)   // planned target wins
    }

    // BAK-235 — a loaded progression suggestion still beats the planned target.
    func testSuggestionBeatsPlannedTarget() async throws {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: MetTargetHistoryRepository(variationID: nil),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(plannedWorkout([SetSpec(reps: 15, rir: 3, type: .warmup),
                                       SetSpec(reps: 12, rir: 2, type: .working, weight: 80)]))
        m.beginSets()
        m.skipSet()   // warmup → the working set
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        let s = try XCTUnwrap(m.currentSuggestion)
        XCTAssertEqual(s.weight, 62.5, accuracy: 0.001)     // 60 + 2.5
        XCTAssertEqual(m.seedWeight, 62.5, accuracy: 0.001) // suggestion beats the 80 kg target
    }

    // BAK-235 — the planned target also beats a working set already logged this
    // session (planned > session > history in the fallback chain).
    func testPlannedTargetBeatsSetLoggedThisSession() {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: EmptyHistoryRepository(),
            sessionWriter: MockSessionWriter())
        m.startWorkout(plannedWorkout([SetSpec(reps: 12, rir: 2, type: .working),
                                       SetSpec(reps: 10, rir: 1, type: .working, weight: 80)]))
        m.beginSets()
        m.logSet(reps: 12, weight: 100)   // → rest
        m.afterRest()                     // → set 2 (planned 80)
        XCTAssertEqual(m.seedWeight, 80, accuracy: 0.001)
    }

    // BAK-235 — a target prescribed for the planned exercise must not seed a
    // swapped-in replacement; the swap falls through to session/history (here 0).
    func testPlannedTargetIgnoredWhenExerciseSwapped() {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: EmptyHistoryRepository(),
            sessionWriter: MockSessionWriter())
        m.startWorkout(plannedWorkout([SetSpec(reps: 12, rir: 2, type: .working, weight: 80)]))
        m.beginSets()
        m.swap(exerciseIndex: 0,
               to: Exercise(name: "Cable Fly", muscleGroup: "Chest", variations: []))
        XCTAssertEqual(m.seedWeight, 0, accuracy: 0.001)   // never logged → 0, not 80
    }

    // BAK-207 — slot matching must survive the global-order write: `logSet`
    // stamps `order` with the workout-wide step index, so a second exercise's
    // history rows never carry 0-based orders. Each pyramid slot must get its
    // own prior weight back (positional match), not the top set's.
    func testSecondExercisePyramidSlotsMatchPositionally() throws {
        let opener = Exercise(name: "Flat Press", muscleGroup: "Chest", variations: [])
        let pyramid = Exercise(name: "Incline Press", muscleGroup: "Chest", variations: [])
        let w = Workout(name: "Push", order: 0, exercises: [
            WorkoutExercise(exercise: opener, variationID: nil, supersetGroup: nil,
                            sets: [SetSpec(reps: 15, rir: 3, type: .warmup),
                                   SetSpec(reps: 12, rir: 2, type: .working)]),
            WorkoutExercise(exercise: pyramid, variationID: nil, supersetGroup: nil,
                            sets: [SetSpec(reps: 12, rir: 2, type: .working),
                                   SetSpec(reps: 10, rir: 1, type: .working),
                                   SetSpec(reps: 8,  rir: 0, type: .working)]),
        ])
        let m = makeModel()
        m.startWorkout(w)
        m.autoProgress = false   // repeat-last → the suggestion IS the matched slot
        // Last session's pyramid rows as production wrote them: global step
        // indices 2/3/4 (the opener consumed steps 0–1), 12@60 → 10@70 → 8@80.
        let history = [
            SessionSet(exerciseID: pyramid.id, order: 2, reps: 12, weight: 60, type: .working),
            SessionSet(exerciseID: pyramid.id, order: 3, reps: 10, weight: 70, type: .working),
            SessionSet(exerciseID: pyramid.id, order: 4, reps: 8,  weight: 80, type: .working),
        ]
        let expected: [Double] = [60, 70, 80]
        let pyramidSteps = m.steps.filter { $0.exIdx == 1 }
        XCTAssertEqual(pyramidSteps.count, 3)
        for (slot, step) in pyramidSteps.enumerated() {
            let s = try XCTUnwrap(m.suggestion(forStep: step, history: history))
            XCTAssertEqual(s.weight, expected[slot], accuracy: 0.001,
                           "slot \(slot) must repeat its own prior weight, not the top set's")
        }
    }

    // Warmup sets get no suggestion even with history.
    func testWarmupStepHasNoSuggestion() async {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: MetTargetHistoryRepository(),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets() // step 0 = warmup
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        XCTAssertNil(m.currentSuggestion)
    }

    // BAK-63 — effective rest = the workout's override, else the global default.
    func testEffectiveRestUsesPerWorkoutOverride() {
        let m = makeModel()
        var w = ActiveWorkoutSample.workout
        w.restSeconds = 120
        m.startWorkout(w)
        XCTAssertEqual(m.restTotal, 120, accuracy: 0.001)
    }

    func testEffectiveRestFallsBackToGlobalDefault() {
        let m = makeModel()
        m.defaultRestSeconds = 75
        var w = ActiveWorkoutSample.workout
        w.restSeconds = nil
        m.startWorkout(w)
        XCTAssertEqual(m.restTotal, 75, accuracy: 0.001)
    }

    // Swap now picks from the full catalog (the picker pre-filters to the current
    // muscle group, with All/search to reach anything). Loading groups by muscle,
    // preserving first-appearance order.
    private struct StubCatalog: SwapCatalogProviding {
        let exercises: [Exercise]
        func catalog() async throws -> [Exercise] { exercises }
    }

    func testLoadCatalogGroupsByMuscle() async {
        let stub = StubCatalog(exercises: [
            Exercise(name: "Bench", muscleGroup: "Chest", variations: []),
            Exercise(name: "Fly", muscleGroup: "Chest", variations: []),
            Exercise(name: "Row", muscleGroup: "Back", variations: []),
        ])
        let m = ActiveWorkoutModel(exerciseRepo: stub,
                                   historyRepo: MockHistoryRepository(),
                                   sessionWriter: MockSessionWriter())
        await m.loadCatalog()
        XCTAssertEqual(m.catalog.map(\.muscle), ["Chest", "Back"])   // first-appearance order
        XCTAssertEqual(m.catalog.first?.exercises.count, 2)
        XCTAssertNil(m.catalogError)
    }

    // Swapping to a catalog id resolves the exercise and drives the displayed name,
    // including across muscle groups (the point of "swap for any exercise").
    func testSwapByCatalogIDUpdatesDisplayedExercise() async {
        let target = Exercise(name: "Romanian Deadlift", muscleGroup: "Legs", variations: [])
        let m = ActiveWorkoutModel(
            exerciseRepo: StubCatalog(exercises: [
                target, Exercise(name: "Bench", muscleGroup: "Chest", variations: []),
            ]),
            historyRepo: MockHistoryRepository(),
            sessionWriter: MockSessionWriter())
        m.startWorkout(ActiveWorkoutSample.workout)
        await m.loadCatalog()
        XCTAssertFalse(m.isSwapped(0))
        m.swap(exerciseIndex: 0, toCatalogID: target.id)
        XCTAssertTrue(m.isSwapped(0))
        XCTAssertEqual(m.displayName(forExercise: 0), "Romanian Deadlift")
        XCTAssertEqual(m.displayedExercise(forExercise: 0).id, target.id)
    }

    func testSwapByUnknownCatalogIDIsNoOp() async {
        let m = started()
        await m.loadCatalog()
        m.swap(exerciseIndex: 0, toCatalogID: UUID())   // not in catalog
        XCTAssertFalse(m.isSwapped(0))
    }

    // BAK-81 — the progression suggestion follows the SWAPPED-in exercise's history,
    // not the planned slot's. The planned bench has no history; the swapped exercise
    // has a met-target history, so a suggestion only appears after the swap.
    func testSuggestionFollowsSwappedExerciseHistory() async throws {
        let alt = Exercise(name: "Barbell Bench", muscleGroup: "Chest", variations: [])
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: PerExerciseHistoryRepository(withHistory: alt.id),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
        m.skipSet()  // step 0 warmup → step 1 (bench working, target 12)

        // Planned bench has no history → no suggestion.
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        XCTAssertNil(m.currentSuggestion)

        // Swap to the exercise that DOES have met-target history → suggestion appears
        // and seeds the stepper from the swapped exercise (60 + 2.5 increment).
        m.swap(exerciseIndex: 0, to: alt)
        await m.loadSuggestion(forStepIndex: m.stepIdx)
        let s = try XCTUnwrap(m.currentSuggestion)
        XCTAssertEqual(s.weight, 62.5, accuracy: 0.001)
        XCTAssertEqual(m.seedWeight, 62.5, accuracy: 0.001)
    }

    // BAK-81 — PR detection compares the swapped exercise's logged set against the
    // swapped exercise's baseline, not the planned slot's. The swapped-in exercise has
    // a high prior est-1RM (~84 kg), so a light logged set must NOT count as a PR.
    // (On the planned slot's empty baseline it would wrongly read as a PR.)
    func testPRBaselineFollowsSwappedExercise() async {
        let alt = Exercise(name: "Barbell Bench", muscleGroup: "Chest", variations: [])
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: PerExerciseHistoryRepository(withHistory: alt.id),
            sessionWriter: MockSessionWriter())
        m.startWorkout(ActiveWorkoutSample.workout)
        m.swap(exerciseIndex: 0, to: alt)
        await m.loadPRBaselines()
        m.beginSets()
        m.skipSet()                    // → step 1 (working) on the swapped exercise
        m.logSet(reps: 1, weight: 10)  // est-1RM ~10 ≪ 84 baseline → not a PR
        XCTAssertEqual(m.summary.prCount, 0)
    }

    // MARK: - BAK-229: suggestion lifecycle is model-owned

    private func metTargetModel() -> ActiveWorkoutModel {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: MetTargetHistoryRepository(),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
        return m
    }

    // The previous step's suggestion is cleared SYNCHRONOUSLY on step advance —
    // WatchSyncBridge.sync() runs synchronously inside the stepIdx onChange, so
    // any suggestion still present there would be sent (and could be persisted
    // by a watch "Log set") as the NEW step's target.
    func testStepAdvanceClearsSuggestionSynchronously() async {
        let m = metTargetModel()
        m.skipSet()                       // warmup → step 1 (working)
        await m.awaitSuggestion()
        XCTAssertNotNil(m.currentSuggestion)
        m.skipSet()                       // → step 2
        XCTAssertNil(m.currentSuggestion) // cleared before any async reload lands
    }

    func testJumpClearsSuggestionSynchronously() async {
        let m = metTargetModel()
        m.skipSet()
        await m.awaitSuggestion()
        XCTAssertNotNil(m.currentSuggestion)
        m.jump(toExerciseIndex: 1)
        XCTAssertNil(m.currentSuggestion)
    }

    // A same-step swap changes the displayed exercise (and its history), so it
    // invalidates the suggestion the same way a step change does.
    func testSwapClearsSuggestionSynchronously() async {
        let m = metTargetModel()
        m.skipSet()
        await m.awaitSuggestion()
        XCTAssertNotNil(m.currentSuggestion)
        m.swap(exerciseIndex: 0, to: Exercise(name: "Pec Deck", muscleGroup: "Chest", variations: []))
        XCTAssertNil(m.currentSuggestion)
    }

    // A history fetch that completes after the step moved on is dropped — its
    // result belongs to the step we left. (Without the guard, the bench
    // suggestion below would land while we're on the history-less incline.)
    func testStaleSuggestionLoadForLeftStepIsDropped() async {
        let m = ActiveWorkoutModel(
            exerciseRepo: MockSwapAlternativesRepository(),
            historyRepo: PerExerciseHistoryRepository(withHistory: ActiveWorkoutSample.bench.id),
            sessionWriter: MockSessionWriter(),
            autoProgress: true)
        m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
        m.skipSet()                              // → step 1 (bench working — has history)
        m.jump(toExerciseIndex: 1)               // leave for incline (no history)
        await m.loadSuggestion(forStepIndex: 1)  // the stale step-1 fetch now completes
        XCTAssertNil(m.currentSuggestion)        // dropped, not written
    }

    // BAK-81 — the "SWAPPED" eyebrow should reflect an actual exercise change, not a
    // variation-only swap: isExerciseSwapped is false when only the variation changed
    // (same exercise), true when the exercise id changes.
    func testIsExerciseSwappedDistinguishesVariationOnlyChange() {
        let m = started()
        let planned = m.workout.exercises[0].exercise
        m.swap(exerciseIndex: 0, to: planned, variationID: UUID())   // same exercise, new variation
        XCTAssertTrue(m.isSwapped(0))
        XCTAssertFalse(m.isExerciseSwapped(0))
        m.swap(exerciseIndex: 0, to: Exercise(name: "Pec Deck", muscleGroup: "Chest", variations: []))
        XCTAssertTrue(m.isExerciseSwapped(0))
    }
}

/// History only for a specific exercise id — proves suggestion/baseline follow the
/// *displayed* (possibly swapped-in) exercise, not the planned slot. The with-history
/// exercise hit its working target (12 @ 60) so an autoProgress suggestion bumps.
private struct PerExerciseHistoryRepository: HistoryRepository {
    let withHistory: Exercise.ID
    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        guard exerciseID == withHistory else { return [] }
        // Realistic *global* step orders, as production `logSet` writes them —
        // never 0-based per-exercise values (BAK-207).
        return [HistoricSetGroup(
            id: UUID(), date: Date.now.addingTimeInterval(-2 * 86_400),
            sets: [SessionSet(exerciseID: exerciseID, order: 4, reps: 15, weight: 40, type: .warmup),
                   SessionSet(exerciseID: exerciseID, order: 5, reps: 12, weight: 60, type: .working),
                   SessionSet(exerciseID: exerciseID, order: 6, reps: 10, weight: 60, type: .working),
                   SessionSet(exerciseID: exerciseID, order: 7, reps: 8,  weight: 60, type: .working)])]
    }
}
