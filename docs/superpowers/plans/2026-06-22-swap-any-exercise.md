# Swap for Any Exercise — Implementation Plan

**Status:** Implemented in PR [#64](https://github.com/BAKERSLCB/Pulse/pull/64)
(`feat: swap any exercise from the full catalog during a workout`). Checkboxes
reflect the as-built change.

**Goal:** Let the in-workout Swap sheet swap the current exercise for **any**
catalog exercise — related lifts first (pre-filtered to its muscle group), with
All / search to reach everything — by reusing the builders' `ExercisePickerSheet`
in `.replace` mode.

**Architecture:** The flow's lightweight same-muscle list is replaced by the
existing full-catalog picker. The flow-local repository protocol changes from
"same-muscle alternatives" to "the whole catalog"; `ActiveWorkoutModel` loads +
groups it (mirroring the builder) and resolves a picked id back to an `Exercise`.
The name-only `swap(_:to:)` is untouched, so the session override, the
`· SWAPPED` eyebrow, and the Live-Activity / Watch projections are unchanged.

**Tech Stack:** SwiftUI, `@Observable`, Swift Concurrency, XCTest, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-06-22-swap-any-exercise-design.md`

---

## Conventions

- No new `.swift` files were added (the Swap sheet already existed), so no
  `project.yml` edit / `xcodegen generate` was required for the project graph.
- Theme tokens only; accessibility ids reuse the picker's
  (`picker-filter-<X>`, `picker-row-<Name>`, `exercise-search`).
- The `PulseUITests` swap test reaches the catalog via **All** (not a fixed
  muscle section) because the active mock workout varies by weekday (BAK-64).

---

## Task 1: Flow seam → full catalog
**Files:** `Pulse/Core/Data/ActiveWorkoutRepositories.swift`,
`Pulse/Core/Data/Mocks/ActiveWorkoutMocks.swift`, `Pulse/App/AppShell.swift`

- [x] Rename `SwapAlternativesProviding.alternatives(muscleGroup:)` →
  `SwapCatalogProviding.catalog() async throws -> [Exercise]`.
- [x] `CatalogSwapAlternatives.catalog()` returns `exercises.fetchCatalog()`.
- [x] `MockSwapAlternativesRepository.catalog()` returns a multi-muscle catalog
  (Chest/Triceps/Shoulders/Back/Legs) so All / search are exercisable.
- [x] `AppShell` types the local as `SwapCatalogProviding` (mock vs
  `CatalogSwapAlternatives` unchanged otherwise).

## Task 2: `ActiveWorkoutModel` — load, group, swap-by-id
**Files:** `Pulse/Features/ActiveWorkout/ActiveWorkoutModel.swift`

- [x] Add `catalog: [BuilderCatalogGroup]`, `catalogLoading`, `catalogError`.
- [x] `loadCatalog()` — lazy; `catalog = group(try await exerciseRepo.catalog())`;
  inline error. Private static `group(_:)` mirrors the builder (first-appearance
  muscle order).
- [x] `swap(exerciseIndex:toCatalogID:)` — resolve via `catalogByID`, delegate to
  `swap(_:to:)`; unknown id = no-op.
- [x] `displayedExercise(forExercise:)` — swapped-in else planned; backs the
  picker seed (muscle filter + self-dim) and `displayName`.
- [x] Remove the superseded `alternatives(for:)`.

## Task 3: Swap sheet hosts the picker
**Files:** `Pulse/Features/ActiveWorkout/Sheets/SwapSheet.swift`

- [x] Replace the bespoke list with `ExercisePickerSheet(mode: .replace,
  initialMuscles: [current.muscleGroup], alreadyAdded: [current.id], …)`;
  `onConfirm` → `swap(exerciseIndex:toCatalogID:)`; `.task` lazy-loads the
  catalog. (`swap(_:to:)` already clears `activeSheet`, so a pick dismisses.)

## Task 4: Sheet presentation
**Files:** `Pulse/Features/ActiveWorkout/ActiveWorkoutFlowView.swift`

- [x] In the shared `.sheet(item:)`, give `.swap` the `.large` detent, hide the
  **system** drag indicator (picker has its own grabber), and match
  `presentationCornerRadius` to `theme.radiusSheet`. History / Jump unchanged.

## Task 5: Tests
**Files:** `PulseTests/ActiveWorkout/ActiveWorkoutModelTests.swift`,
`ActiveWorkoutMocksTests.swift`, `ActiveWorkoutRealAdaptersTests.swift`,
`PulseUITests/ActiveWorkoutFlowTests.swift`

- [x] Model: `testLoadCatalogGroupsByMuscle`,
  `testSwapByCatalogIDUpdatesDisplayedExercise` (cross-muscle),
  `testSwapByUnknownCatalogIDIsNoOp`. (Replaces the old
  `testAlternativesExcludeCurrentExercise` — self-exclusion is now the picker's
  `alreadyAdded` dim.)
- [x] Mocks: `testCatalogSpansMultipleMuscleGroups`.
- [x] Real adapter: `testSwapAdapterReturnsFullCatalog` (== `fetchCatalog()`).
- [x] UI: `testSwapShowsSwappedEyebrow` — ⇆ Swap → **All** → tap
  `picker-row-Back Squat` → eyebrow contains `SWAPPED`.

---

## Verification

- [x] CI `build-test` green on PR #64 (full unit + UI suite; the swap tests and
  64 others pass). One unrelated flaky save-retry UI test was de-flaked in a
  separate commit (`wait` 20s→40s, matching the sibling offline test).
- [ ] Human review of PR #64 (the workflow's review gate) — pending.

## Notes on scope / non-goals (from the spec)

Swap stays session-only and name-only (logged sets still carry the planned
slot's exercise/variation); no variation choice while swapping; one-for-one
(no multi-select). Attributing logged sets to the swapped-in exercise and
carrying a chosen variation are future work.
