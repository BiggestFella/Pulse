# In-Workout Variation Swap Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a user change an exercise's **variation** (not just the exercise) during an active-workout swap, and log/attribute sets to the chosen variation.

**Architecture:** The session swap override grows from `slot → Exercise` to `slot → (Exercise, variationID)`. The builders' `ExercisePickerSheet` (already used by the swap sheet in `.replace` mode) gains variation selection in replace mode; the current exercise becomes selectable. `ActiveWorkoutModel.logSet` attributes logged sets to the resolved override exercise+variation, so existing history/PR code (already keyed on `SessionSet.(exerciseID, variationID)`) works unchanged.

**Tech Stack:** SwiftUI, iOS 17+, `@Observable` MVVM, XcodeGen project, XCTest + XCUITest. Spec: `docs/superpowers/specs/2026-06-29-in-workout-variation-swap-spec.md`. Linear: BAK-72.

**Conventions:** Build/test via simulator. Each task: write test → see it fail → implement → see it pass → commit. Run a single test with:
`xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PulseTests/ActiveWorkoutModelTests/<name> test`
Run the unit class with `-only-testing:PulseTests/ActiveWorkoutModelTests`. No new `.swift` files are added, so no `xcodegen generate` is required — but run it if a build can't find a symbol.

---

## Non-goals / known limitations (do not implement)

- The in-session **summary** PR receipt stays slot-based (groups logged sets by the planned slot's exercise and compares against the planned exercise's baseline). For a *swapped* exercise this is an approximation that already existed; leave it. Persisted `SessionSet`s carry the correct override attribution, so History/Stats are correct.
- Live Activity / Watch snapshots show the exercise name only (no variation). Out of scope.
- No catalog editing, no editing the saved routine (override is session-only).

---

## Task 1: Session override carries the variation

**Files:**
- Modify: `Pulse/Features/ActiveWorkout/ActiveWorkoutModel.swift` (line 28 `swaps` type; lines 243-253 swap methods; lines 358-369 display resolution)
- Test: `PulseTests/ActiveWorkout/ActiveWorkoutModelTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `ActiveWorkoutModelTests`:

```swift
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
```

Also update the existing swap test (currently at lines 161-163) — the override is no longer a bare `Exercise`:

```swift
// AC11 — swap is session-only, does not mutate workout
func testSwapWritesOverrideWithoutMutatingWorkout() {
    let m = started()
    let alt = Exercise(name: "Pec Deck", muscleGroup: "Chest", variations: [])
    m.swap(exerciseIndex: 0, to: alt)
    XCTAssertEqual(m.swaps[0]?.exercise, alt)
    XCTAssertEqual(m.displayName(forExercise: 0), "Pec Deck")
    XCTAssertEqual(m.workout.exercises[0].exercise.name, "Flat Machine Press") // untouched
}
```

- [ ] **Step 2: Run tests, verify they fail**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PulseTests/ActiveWorkoutModelTests test`
Expected: FAIL — `displayedVariationID`/`displayedVariationName` don't exist; `swap(_:to:variationID:)` label not found; `m.swaps[0]?.exercise` won't compile.

- [ ] **Step 3: Add the override type**

At the top of `ActiveWorkoutModel.swift` (after the imports, before `@Observable final class ActiveWorkoutModel`), add:

```swift
/// A session-only swap override for one exercise slot: which exercise is shown
/// and which variation of it. Session-only — never edits the saved workout.
struct ExerciseSelection: Equatable {
    var exercise: Exercise
    var variationID: Variation.ID?
}
```

- [ ] **Step 4: Change the `swaps` store type**

Replace line 28:

```swift
    private(set) var swaps: [Int: Exercise] = [:]
```

with:

```swift
    private(set) var swaps: [Int: ExerciseSelection] = [:]
```

(`startWorkout` already resets `swaps = [:]` at line 96 — leave it.)

- [ ] **Step 5: Update the swap methods**

Replace the two `swap` methods (lines 243-253):

```swift
    func swap(exerciseIndex exIdx: Int, to alt: Exercise, variationID: Variation.ID? = nil) {
        swaps[exIdx] = ExerciseSelection(exercise: alt,
                                         variationID: variationID ?? alt.defaultVariationID)
        activeSheet = nil
    }

    /// Swap to a catalog exercise chosen in the picker. Resolves the id against the
    /// loaded catalog; an unknown id is a no-op (the row came from that catalog).
    func swap(exerciseIndex exIdx: Int, toCatalogID id: Exercise.ID, variationID: Variation.ID? = nil) {
        guard let exercise = catalogByID[id] else { return }
        swap(exerciseIndex: exIdx, to: exercise, variationID: variationID)
    }
```

- [ ] **Step 6: Update display resolution**

Replace `displayedExercise(forExercise:)` (lines 361-363) and add the two variation helpers right after it:

```swift
    func displayedExercise(forExercise exIdx: Int) -> Exercise {
        swaps[exIdx]?.exercise ?? workout.exercises[exIdx].exercise
    }

    /// The variation currently shown/logged for a slot — the override's variation
    /// if swapped, else the planned `WorkoutExercise.variationID`.
    func displayedVariationID(forExercise exIdx: Int) -> Variation.ID? {
        if let sel = swaps[exIdx] { return sel.variationID }
        return workout.exercises[exIdx].variationID
    }

    /// The display name of the resolved variation, or nil if the resolved
    /// exercise has no matching variation.
    func displayedVariationName(forExercise exIdx: Int) -> String? {
        let ex = displayedExercise(forExercise: exIdx)
        let vid = displayedVariationID(forExercise: exIdx)
        return ex.variations.first { $0.id == vid }?.name
    }
```

(`isSwapped` at line 369 — `swaps[exIdx] != nil` — needs no change; a variation-only override still creates an entry, so it reports `true`.)

- [ ] **Step 7: Run tests, verify they pass**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PulseTests/ActiveWorkoutModelTests test`
Expected: PASS (all four tests above plus the rest of the class).

- [ ] **Step 8: Commit**

```bash
git add Pulse/Features/ActiveWorkout/ActiveWorkoutModel.swift PulseTests/ActiveWorkout/ActiveWorkoutModelTests.swift
git commit -m "feat(active): swap override carries variation [BAK-72]"
```

---

## Task 2: Logged sets attribute to the override exercise + variation

**Files:**
- Modify: `Pulse/Features/ActiveWorkout/ActiveWorkoutModel.swift` (`logSet`, lines 155-162)
- Test: `PulseTests/ActiveWorkout/ActiveWorkoutModelTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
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
```

- [ ] **Step 2: Run tests, verify they fail**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PulseTests/ActiveWorkoutModelTests/testLogSetAttributesToOverrideExerciseAndVariation test`
Expected: FAIL — `loggedSets[0]?.exerciseID` is the planned exercise (currently `logSet` reads the planned slot).

- [ ] **Step 3: Resolve attribution from the override in `logSet`**

In `logSet` replace lines 159-160:

```swift
        let exID = workout.exercises[step.exIdx].exercise.id
        let varID = workout.exercises[step.exIdx].variationID
```

with:

```swift
        let exID = displayedExercise(forExercise: step.exIdx).id
        let varID = displayedVariationID(forExercise: step.exIdx)
```

(The `SessionSet(...)` line below it already uses `exID`/`varID` — leave it.)

- [ ] **Step 4: Run tests, verify they pass**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PulseTests/ActiveWorkoutModelTests test`
Expected: PASS (both new tests plus the existing logging tests, which use no override and stay green).

- [ ] **Step 5: Commit**

```bash
git add Pulse/Features/ActiveWorkout/ActiveWorkoutModel.swift PulseTests/ActiveWorkout/ActiveWorkoutModelTests.swift
git commit -m "feat(active): log sets against the swapped variation [BAK-72]"
```

---

## Task 3: Variation selection in the picker's replace mode

**Files:**
- Modify: `Pulse/Features/Builders/ExercisePickerSheet.swift` (params, `onAppear` seed, `footer` gate + label, `row`, variation-picker gate)

This is a SwiftUI view change; it is verified by a clean build here and by the XCUITest in Task 6. No unit test (the repo tests views via XCUITest).

- [ ] **Step 1: Add the two replace-mode inputs**

After the `mode` property (line 11) add:

```swift
    /// Replace mode: variations to pre-seed (e.g. the current exercise's current
    /// variation) so its inline picker opens on the right value.
    var preselectedVariations: [Exercise.ID: Variation.ID] = [:]
    /// Replace mode: an exercise id to start selected (so its variation menu shows
    /// immediately). Used to surface the current exercise's variation switcher.
    var preselect: Exercise.ID? = nil
```

- [ ] **Step 2: Seed selection/variation on appear**

Replace the `.onAppear` block (lines 41-45):

```swift
        .onAppear {
            guard !didSeed else { return }
            active = Set(initialMuscles)
            chosenVariation = preselectedVariations
            if let pre = preselect { selected = [pre] }
            didSeed = true
        }
```

- [ ] **Step 3: Show the variation picker whenever a row is selected (not only `.add`)**

Replace lines 194-196:

```swift
            if isSel, ex.variations.count > 1 {
                variationPicker(ex)
            }
```

- [ ] **Step 4: Replace-mode tap = select-then-confirm for multi-variation exercises**

Replace the button action in `row(_:)` (lines 172-178). New body:

```swift
            Button {
                guard !added else { return }
                if mode == .replace {
                    if ex.variations.count > 1 {
                        // Select (single-select in replace) and reveal the variation
                        // picker; the footer "Swap" button confirms.
                        selected = [ex.id]
                        if chosenVariation[ex.id] == nil { chosenVariation[ex.id] = ex.defaultVariationID }
                    } else {
                        onConfirm([PickedExercise(id: ex.id, variationID: ex.defaultVariationID)])
                    }
                    return
                }
                if let i = selected.firstIndex(of: ex.id) { selected.remove(at: i); chosenVariation[ex.id] = nil }
                else { selected.append(ex.id); chosenVariation[ex.id] = ex.defaultVariationID }
            } label: {
```

- [ ] **Step 5: Show the footer in replace mode when something is selected, with a fitting label**

Replace line 32:

```swift
            if mode == .add || (mode == .replace && !selected.isEmpty) { footer }
```

In `footer`, replace the confirm `Button`'s label `Text(...)` (lines 154-156) with a computed label:

```swift
            Button { onConfirm(picks()) } label: {
                Text(confirmLabel)
            }
```

And add this computed property next to `picks()` (after line 166):

```swift
    private var confirmLabel: String {
        if mode == .replace { return "Swap exercise" }
        return selected.isEmpty ? "Select exercises" : "Add \(selected.count) selected"
    }
```

(The footer's existing `.disabled(selected.isEmpty)` and `Cancel` button are correct for both modes.)

- [ ] **Step 6: Build to verify the view compiles**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' build-for-testing`
Expected: `** BUILD SUCCEEDED **`. (Builder call sites use defaults for the two new params, so they still compile.)

- [ ] **Step 7: Commit**

```bash
git add Pulse/Features/Builders/ExercisePickerSheet.swift
git commit -m "feat(picker): variation selection in replace mode [BAK-72]"
```

---

## Task 4: Wire the swap sheet to choose a variation

**Files:**
- Modify: `Pulse/Features/ActiveWorkout/Sheets/SwapSheet.swift`

- [ ] **Step 1: Pass the current variation, make the current exercise selectable, confirm with the chosen variation**

Replace the whole `body` (lines 12-29):

```swift
    var body: some View {
        let current = model.displayedExercise(forExercise: exIdx)
        let currentVar = model.displayedVariationID(forExercise: exIdx)
        ExercisePickerSheet(
            catalog: model.catalog,
            loading: model.catalogLoading,
            errorText: model.catalogError,
            alreadyAdded: [],                       // current exercise is selectable (change its variation)
            initialMuscles: [current.muscleGroup],
            mode: .replace,
            preselectedVariations: currentVar.map { [current.id: $0] } ?? [:],
            preselect: current.variations.count > 1 ? current.id : nil,
            onRetry: { Task { await model.loadCatalog() } },
            onCancel: { model.activeSheet = nil },
            onConfirm: { picked in
                if let p = picked.first {
                    model.swap(exerciseIndex: exIdx, toCatalogID: p.id, variationID: p.variationID)
                }
            })
        .task { if model.catalog.isEmpty { await model.loadCatalog() } }
    }
```

Also update the doc comment at the top of the file (lines 3-6) — the current exercise is no longer dimmed:

```swift
/// Swap during a live workout. Hosts the same full-catalog `ExercisePickerSheet`
/// the builders use, in `.replace` mode and pre-filtered to the current
/// exercise's muscle group. The current exercise is selectable so you can keep it
/// but change its variation; exercises with 2+ variations show an inline picker.
```

- [ ] **Step 2: Build to verify**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' build-for-testing`
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 3: Commit**

```bash
git add Pulse/Features/ActiveWorkout/Sheets/SwapSheet.swift
git commit -m "feat(active): swap sheet picks variation [BAK-72]"
```

---

## Task 5: Show the selected variation on the active-set header

**Files:**
- Modify: `Pulse/Features/ActiveWorkout/ActiveSetView.swift` (the variation chip, lines 130-135)

The current chip shows `exercise.exercise.variations.first` (always the first, ignoring the real selection) and hides once swapped. Make it show the resolved variation and stay visible.

- [ ] **Step 1: Replace the variation chip**

Replace lines 130-135:

```swift
            if let varName = model.displayedVariationName(forExercise: exIdx) {
                Button { model.activeSheet = .swap } label: {
                    Text("\(varName) ⇆").font(.system(.caption2, design: .monospaced)).foregroundStyle(theme.ink)
                }
                .accessibilityIdentifier("active.variationChip")
            }
```

- [ ] **Step 2: Build to verify**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' build-for-testing`
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 3: Commit**

```bash
git add Pulse/Features/ActiveWorkout/ActiveSetView.swift
git commit -m "feat(active): show the selected variation on the set header [BAK-72]"
```

---

## Task 6: Mock catalog variation + acceptance test + full suite

**Files:**
- Modify: `Pulse/Core/Data/Mocks/ActiveWorkoutMocks.swift` (`MockSwapAlternativesRepository.catalog()`)
- Modify: `PulseUITests/ActiveWorkoutFlowTests.swift`

The `-uiMock` swap catalog is `MockSwapAlternativesRepository` and currently has no multi-variation exercise, so the picker never shows a variation menu. Add one, then drive it from a UI test.

- [ ] **Step 1: Add a multi-variation exercise to the mock swap catalog**

In `MockSwapAlternativesRepository.catalog()` add this entry to the returned array (e.g. after `Romanian Deadlift`):

```swift
         Exercise(name: "Leg Press", muscleGroup: "Legs",
                  variations: [Variation(name: "45°", equipment: nil),
                               Variation(name: "Horizontal", equipment: nil)]),
```

- [ ] **Step 2: Write the failing acceptance test**

Add to `ActiveWorkoutFlowTests`. It already has `private func launch()`, a `private func startAndBegin(_:)` helper (taps `today.hero.start` → `pre.begin` → waits for `active.log`), and `testSwapShowsSwappedEyebrow` which opens swap with these exact identifiers.

```swift
// BAK-72 — swapping to a multi-variation exercise lets you pick the variation,
// and the chosen variation shows on the header chip.
func testSwapPicksVariationAndShowsItOnHeader() {
    let app = launch()
    startAndBegin(app)
    app.buttons["active.chip.swap"].tap()
    XCTAssertTrue(app.buttons["picker-filter-All"].waitForExistence(timeout: 3))
    app.buttons["picker-filter-All"].tap()             // browse the whole catalog
    XCTAssertTrue(app.buttons["picker-row-Leg Press"].waitForExistence(timeout: 3))
    app.buttons["picker-row-Leg Press"].tap()          // selects (does not confirm); variation menu appears
    let varMenu = app.buttons["picker-variation-Leg Press"]
    XCTAssertTrue(varMenu.waitForExistence(timeout: 3))
    varMenu.tap()
    app.buttons["Horizontal"].tap()                    // choose non-default variation from the menu
    app.buttons["picker-confirm"].tap()                // footer "Swap exercise"
    // Header now shows the swapped exercise and the chosen variation.
    XCTAssertTrue(app.staticTexts["active.exerciseName"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.staticTexts["active.exerciseName"].label, "Leg Press.")
    XCTAssertTrue(app.buttons["active.variationChip"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["active.variationChip"].label.contains("Horizontal"))
}

// BAK-72 — a single-variation (or no-variation) catalog exercise confirms on a
// single tap with no variation step (unchanged behaviour).
func testSwapSingleVariationConfirmsImmediately() {
    let app = launch()
    startAndBegin(app)
    app.buttons["active.chip.swap"].tap()
    XCTAssertTrue(app.buttons["picker-filter-All"].waitForExistence(timeout: 3))
    app.buttons["picker-filter-All"].tap()
    XCTAssertTrue(app.buttons["picker-row-Back Squat"].waitForExistence(timeout: 3))
    app.buttons["picker-row-Back Squat"].tap()         // 0 variations → confirms immediately
    XCTAssertTrue(app.staticTexts["active.exerciseName"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.staticTexts["active.exerciseName"].label, "Back Squat.")
}
```

> Menu items: the variation `Menu` exposes each option as a button labelled by the variation name, so `app.buttons["Horizontal"]` resolves the open menu's item. If the menu query is flaky on the runner, fall back to `app.collectionViews.buttons["Horizontal"]`.

- [ ] **Step 3: Run the acceptance tests, verify the first fails before the app changes are present**

If running this task in isolation against an un-implemented build it FAILS (no variation menu). With Tasks 1-5 done it should PASS. Run:
`xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PulseUITests/ActiveWorkoutFlowTests/testSwapPicksVariationAndShowsItOnHeader test`
Expected (with Tasks 1-5 done): PASS.

- [ ] **Step 4: Run the full required suite**

Run: `xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 3 clean test`
Expected: `** TEST SUCCEEDED **` — all unit + UI tests green.

- [ ] **Step 5: Commit**

```bash
git add Pulse/Core/Data/Mocks/ActiveWorkoutMocks.swift PulseUITests/ActiveWorkoutFlowTests.swift
git commit -m "test(active): acceptance for in-workout variation swap [BAK-72]"
```

---

## Final verification

- [ ] Full suite green (Task 6 Step 4).
- [ ] Manual sanity (optional, simulator): start a workout → ⇆ Swap → tap the current/Leg Press row → pick a different variation → Swap → header chip shows the new variation; log a set; finish → the logged set is attributed to the chosen variation.
- [ ] Push branch `feature/bak-72-variation-swap`, open PR titled `BAK-72: in-workout variation swap`, body `Closes BAK-72`, link the spec.

## Spec coverage check

- Spec AC1 (picker pre-filtered, current selectable) → Task 4 (`alreadyAdded: []`, `initialMuscles`).
- AC2 (same exercise, switch variation → logged + labelled) → Tasks 1, 2, 5; UI Task 6.
- AC3 (new exercise, non-default variation) → Tasks 3, 4; UI Task 6 (`testSwapPicksVariationAndShowsItOnHeader`).
- AC4 (0/1-variation → no picker, single-tap) → Task 3 Step 4; UI Task 6 (`testSwapSingleVariationConfirmsImmediately`).
- AC5/AC6 (logged sets carry override exercise+variation → history/PRs) → Task 2.
- AC7 (session-only) → Task 1 (override store; `startWorkout` resets; workout untouched — existing test).
