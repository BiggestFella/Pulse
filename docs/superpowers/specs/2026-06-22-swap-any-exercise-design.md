# Swap for Any Exercise — Design

**Date:** 2026-06-22
**Status:** Implemented — PR [#64](https://github.com/BAKERSLCB/Pulse/pull/64)
**Linear:** — (direct in-session request; no ticket filed)
**Related:** Builds on the active-flow Swap sheet
(`2026-05-31-workout-active-flow-spec.md`) and reuses the builders' exercise
picker (`2026-06-13-targets-exercise-picker-design.md`).

## Problem

Mid-workout, the **Swap** sheet (`SwapSheet`) lists only **same-muscle-group**
alternatives — it calls `ActiveWorkoutModel.alternatives(for:)`, which fetches
`SwapAlternativesProviding.alternatives(muscleGroup:)` and drops the current
exercise. So if you want to swap a lift for something **outside** its muscle
group (a different movement entirely), you can't: the sheet never shows it.

Meanwhile the Library builders already have a full-catalog
`ExercisePickerSheet` (search, muscle-filter chips, A–Z scrubber, single-tap
`.replace` mode) that browses the *whole* catalog.

## Goal

Let a user swap the current exercise for **any** exercise in the catalog, while
still surfacing **related lifts first** — open the full picker pre-filtered to
the current exercise's muscle group, with **All** / search to reach everything.

## Confirmed product decisions

1. **Reuse the builders' `ExercisePickerSheet`** in `.replace` mode rather than
   extend the lightweight list (chosen direction: *"replace with full picker —
   maximum reuse"*). Header reads "REPLACE EXERCISE / Pick a replacement."
2. **Pre-filter to the current exercise's muscle group** (`initialMuscles:
   [current.muscleGroup]`) so related lifts show first; tapping **All** or
   searching reaches the whole catalog (the picker's existing
   sectioned↔alphabetical behaviour).
3. **No swap-to-self:** the currently-displayed exercise is passed as
   `alreadyAdded` so its row is dimmed/disabled.
4. **Single tap swaps** (replace mode confirms immediately); swipe-down cancels
   (no footer in replace mode — consistent with the builder).

## Non-goals (this slice)

- **Changing swap semantics.** Swap stays **session-only and name-only**:
  `swap(_:to:)` records the override in `swaps[exIdx]` and the logged
  `SessionSet` still carries the *planned* slot's `exerciseID`/`variationID`
  (pre-existing behaviour). Attributing logged sets to the swapped-in exercise
  / carrying a chosen variation is a separate change.
- **Variation choice while swapping.** Replace mode seeds the exercise's default
  variation; the active flow ignores it (per above). No inline variation control.
- **Multi-select** (swap is one-for-one).

## User story & acceptance criteria

> As a user mid-workout, I open Swap and see lifts for the same muscle first,
> but I can search or browse All to swap the exercise for anything in the catalog.

1. Tapping **⇆ Swap** opens the full exercise picker, **pre-filtered to the
   current exercise's muscle group** (related lifts shown first).
2. Tapping **All** (or searching) shows the whole catalog across muscle groups;
   selecting an exercise from **another** muscle group swaps to it.
3. The **currently-shown** exercise (planned or already-swapped) is **dimmed**
   and cannot be chosen (no swap-to-self).
4. Choosing an exercise dismisses the sheet and the active screen reflects the
   swap — the eyebrow shows **`· SWAPPED`** and the exercise name updates
   (unchanged `swaps`-based behaviour; Live Activity / Watch projections follow).
5. The catalog loads on first open with a loading state and an inline **Retry**
   on failure (reused from the picker); it is cached for later swaps in the
   session.

## Components

### Flow repository seam — `Core/Data/ActiveWorkoutRepositories.swift`

The flow needs the *whole* catalog, not one muscle group, so the flow-local
protocol changes:

```swift
// was: protocol SwapAlternativesProviding { func alternatives(muscleGroup:) … }
protocol SwapCatalogProviding { func catalog() async throws -> [Exercise] }
```

`CatalogSwapAlternatives` (real adapter) now returns
`exercises.fetchCatalog()`. The mock (`MockSwapAlternativesRepository`) returns a
**multi-muscle** catalog so "All" / search are exercisable under `-uiMock`.

### `ActiveWorkoutModel`

- New state: `catalog: [BuilderCatalogGroup]`, `catalogLoading`, `catalogError`.
- `loadCatalog()` — lazy; groups the flat catalog by muscle (first-appearance
  order), mirroring the builder's grouping; errors surface inline.
- `swap(exerciseIndex:toCatalogID:)` — resolves the picked id against the loaded
  catalog and delegates to the existing `swap(_:to:)` (unknown id = no-op).
- `displayedExercise(forExercise:)` — the swapped-in exercise if swapped, else
  the planned one; seeds the picker's muscle filter and self-dim, and backs
  `displayName`.
- `alternatives(for:)` is **removed** (superseded).

### Swap sheet — `Features/ActiveWorkout/Sheets/SwapSheet.swift`

Becomes a thin host for `ExercisePickerSheet`:

```swift
ExercisePickerSheet(
    catalog: model.catalog, loading: model.catalogLoading, errorText: model.catalogError,
    alreadyAdded: [current.id], initialMuscles: [current.muscleGroup], mode: .replace,
    onRetry: { Task { await model.loadCatalog() } },
    onCancel: { model.activeSheet = nil },
    onConfirm: { picked in if let id = picked.first?.id { model.swap(exerciseIndex: exIdx, toCatalogID: id) } })
.task { if model.catalog.isEmpty { await model.loadCatalog() } }
```

### Presentation — `ActiveWorkoutFlowView`

The shared `.sheet(item:)` gives the Swap case the **large** detent, hides the
**system** drag indicator (the picker draws its own grabber), and matches the
corner radius to the picker's shell (`theme.radiusSheet`). History / Jump keep
the medium-or-large treatment.

## Data & edge cases

- **Catalog ↔ workout identity:** in the live catalog the workout's exercise ids
  come from the same catalog, so `alreadyAdded` dims the real current exercise.
  Under the mock the sample workout's ids differ from the mock catalog, so the
  current row may not dim — mock-only cosmetic, no behaviour impact.
- **Lazy + cached:** `loadCatalog()` runs once (guarded by `catalog.isEmpty`);
  reopening the sheet for another exercise re-seeds the muscle filter without
  refetching.
- **Weekday-varying mock workout (BAK-64):** the active mock workout differs by
  weekday, so the starting muscle group isn't fixed — the UI test reaches a
  known exercise via **All** rather than assuming a section.

## Testing

Acceptance-criteria driven, per CLAUDE.md.

- **Unit (`PulseTests`):** `loadCatalog` groups by muscle (order preserved);
  `swap(_:toCatalogID:)` updates `displayedExercise`/`displayName` incl. across
  muscle groups; unknown id is a no-op; `MockSwapAlternativesRepository.catalog()`
  spans >1 muscle group; `CatalogSwapAlternatives.catalog()` == `fetchCatalog()`.
  The unchanged name-only `swap(_:to:)` keeps its existing coverage (session
  override, Live Activity name).
- **Acceptance / UI:** ⇆ Swap → picker appears → tap **All** → tap a
  different-muscle row (**Back Squat**) → active eyebrow shows `SWAPPED`.

## Out of scope / future

- Attribute logged sets to the swapped-in exercise (+ carry a chosen variation).
- Inline variation choice while swapping. Multi-select / superset-aware swaps.
- A "recently used" or "smart alternatives" ranking above the muscle-group list.
