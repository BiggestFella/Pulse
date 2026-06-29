# In-Workout Variation Swap — Spec

**Date:** 2026-06-29
**Status:** Draft — awaiting approval
**Linear:** [BAK-72](https://linear.app/bakinglions/issue/BAK-72/in-workout-swap-change-exercise-variation-not-just-the-exercise)
**Related:** Directly extends the full-catalog swap from PR
[#64](https://github.com/BAKERSLCB/Pulse/pull/64)
(`2026-06-22-swap-any-exercise-design.md`) and reuses the builders' exercise
picker variation menu (`2026-06-13-targets-exercise-picker-design.md`).

## Problem

Mid-workout, the **Swap** sheet changes the **base exercise only**. It cannot
change the **variation**:

1. **Same exercise, different variation** — e.g. the planned lift is *Leg Press
   (45°)* but the only free machine is the *Horizontal* one. There is no way to
   keep Leg Press and switch its variation.
2. **New exercise, choose its variation** — when swapping to a different exercise
   that has variations (e.g. *Bench Press* → Barbell / Dumbbell / Smith), you
   get the exercise's default variation with no way to pick another.

The data model already supports variations end-to-end: an `Exercise` carries a
`[Variation]` array with a `defaultVariationID`; `WorkoutExercise.variationID`
and `SessionSet.variationID` track the chosen one; history/PRs are keyed by
`(exerciseID, variationID)`. The builders' `ExercisePickerSheet` already shows an
inline variation menu in `.add` mode. The active-workout swap simply never
exposes any of it.

## Goal

In one unified swap sheet, let the user change **both** the exercise and its
variation mid-workout, and have the chosen variation be what gets **logged** and
counted toward history/PRs.

## Confirmed product decisions

1. **Unified swap sheet.** Variation selection lives inside the existing swap
   sheet (the builders' `ExercisePickerSheet`), not a separate action — same
   inline variation menu the builder already uses in `.add` mode, now enabled in
   the swap/`.replace` flow.
2. **Current exercise is selectable (no longer dimmed).** Tapping it keeps the
   exercise but lets you change its variation. (Supersedes the PR #64
   "no swap-to-self / current exercise dimmed" rule.)
3. **Inline variation picker for exercises with ≥2 variations.** Defaults to:
   the **currently-selected** variation for the current exercise, or the
   exercise's **`defaultVariationID`** for any other exercise. Exercises with
   0–1 variations show no picker and behave exactly as today.
4. **Confirm returns `(exercise, variationID?)`.** The session override is
   extended from `slot → Exercise` to `slot → (Exercise, variationID?)` so the
   exercise and its variation always move together and can't drift apart.
5. **Logged sets reflect the override** (see Key behavior change).
6. **Session-only.** Like today's swap, the override applies to *this workout
   only* and never edits the saved routine/program.
7. **Label shows `Exercise · Variation`** in the active workout for an overridden
   slot when a variation is present.

## Key behavior change — logging attribution

Today's swap is **name-only**: a swapped slot still logs its `SessionSet`
against the **originally planned** `exerciseID`/`variationID` (PR #64 deferred
this on purpose). For this feature that has to change, otherwise changing a
variation would be purely cosmetic and "pick a variation of a newly-swapped
exercise" would log against the wrong exercise entirely.

**New rule:** when a slot has a session override, its logged `SessionSet`
carries the **override's** `exerciseID` and `variationID`. Because history and
PRs already key off `SessionSet`'s `(exerciseID, variationID)`, per-variation
and per-exercise history/PRs become correct automatically — no stats-layer
changes.

> ⚠️ This also fixes the pre-existing PR #64 limitation for plain exercise swaps:
> a swapped-in *exercise* (no variation change) will now log against the
> swapped-in exercise rather than the original. This is the correct behavior but
> is a visible change from current shipping behavior — called out for review.

## Non-goals (this slice)

- **Editing the saved routine/program.** Override stays session-only.
- **Adding/renaming variations** or any catalog editing — variations come from
  the server-curated catalog as-is.
- **Multi-select / superset restructuring** — swap remains one-for-one.
- **Retroactively re-attributing** sets already logged earlier in the session
  before the swap (only sets logged after the override use the new attribution;
  matches how swap already works).

## User story & acceptance criteria

> As a user mid-workout, I open Swap and can either keep my exercise but switch
> its variation, or swap to a different exercise and choose which variation —
> and what I actually did is what gets logged.

1. Opening **⇆ Swap** shows the full picker pre-filtered to the current muscle
   group (unchanged from #64), **with the current exercise selectable**.
2. Selecting the **current exercise** and a **different variation**, then
   confirming, updates the slot to that variation; the active-workout label
   reads `Exercise · NewVariation`; the slot shows the "changed" indicator.
3. Selecting a **different exercise that has ≥2 variations** shows an inline
   variation picker defaulted to its `defaultVariationID`; choosing a non-default
   variation and confirming applies that exercise **and** variation.
4. Selecting an exercise with **0 or 1 variation** shows **no** variation picker
   and behaves exactly as today.
5. After any variation/exercise override, **sets logged for that slot record the
   override's `exerciseID` and `variationID`** (verified via the session log /
   history).
6. A set logged for an overridden variation contributes to that variation's
   history/PR, not the originally-planned variation's.
7. The override is **session-only**: the saved routine/program is unchanged after
   the workout.

## Architecture & data flow

- **Override store (`ActiveWorkoutModel`).** Replace `swaps: [Int: Exercise]`
  with an override that carries the variation, e.g. `swaps: [Int:
  ExerciseSelection]` where `ExerciseSelection = (exercise: Exercise,
  variationID: Variation.ID?)`. `swap(exerciseIndex:to:)` /
  `swap(exerciseIndex:toCatalogID:)` gain a `variationID` parameter.
- **Display resolution.** `displayedExercise(forExercise:)` /
  `displayName(forExercise:)` resolve the override's exercise; a new
  `displayedVariationID(forExercise:)` (or equivalent) resolves the override's
  variation, falling back to the planned `WorkoutExercise.variationID`. The label
  composes `name · variationName` when a variation is present.
- **Picker.** Enable the existing `ExercisePickerSheet` variation menu in the
  swap/`.replace` path; pass the current exercise as selectable (drop it from
  `alreadyAdded`) and seed the current variation. Confirm yields
  `PickedExercise(id:, variationID:)` (already exists in `BuilderModels`).
- **Logging.** Where a `SessionSet` is constructed for a slot, source
  `exerciseID`/`variationID` from the resolved override (falling back to the
  planned values when no override). This is the one behavioral change in the
  engine/logging path.
- **Boundaries.** No repository or Supabase changes (catalog already returns
  embedded variations). No stats/history/PR changes (they already key off
  `SessionSet`). Changes are confined to `ActiveWorkoutModel`, the swap sheet
  wiring, and the set-logging construction.

## Testing

Unit (`ActiveWorkoutModel`):
- override with a new variation on the same exercise → `displayedVariationID`
  returns the new variation; label composes correctly.
- override to a new exercise with a non-default variation → resolves that
  exercise + variation.
- logging a set on an overridden slot → `SessionSet.exerciseID`/`variationID`
  equal the override's; with no override → equals the planned values.
- 0/1-variation exercise → no variation offered; behaves as pre-feature.

Acceptance / UI (`PulseUITests`, must stay date-independent and inert for
cross-process work per repo conventions):
- AC2 same-exercise variation switch logs and labels correctly.
- AC3 new-exercise non-default variation applies.
- AC4 single-variation exercise shows no picker.

## Risks / notes

- **Behavior change** to existing exercise-swap logging (see Key behavior
  change) — the main thing to confirm at review.
- Keep the swap sheet's existing muscle pre-filter and search behavior intact;
  this is additive to the picker, not a rewrite.
