# BAK-81 — Progression suggestion & PR baseline don't follow a swapped exercise

**Run:** 20260630-142651-swap-progression
**Branch:** feature/bak-81-swap-progression-baseline (from main @ 3836447)
**Issue:** https://linear.app/bakinglions/issue/BAK-81 (related: BAK-72 / PR #64)

## Problem
After an in-workout swap, in-session reads still use the *planned* slot:
- `loadSuggestion` fetches history by the planned exercise id → stepper pre-fills with
  the planned exercise's suggested weight.
- `loadPRBaselines` + `summary.byExercise` + `logRows` key by planned id → the swapped
  exercise's logged sets are compared against the wrong baseline.
- The "SWAPPED" eyebrow shows even for variation-only changes (`isSwapped` is true).
- (latent) stale `chosenVariation` entries in `ExercisePickerSheet` replace mode.

## Plan
1. `loadSuggestion(forStepIndex:)` — fetch history by `displayedExercise(forExercise:).id`.
2. `loadPRBaselines()` — key baselines by `displayedExercise(forExercise:).id`.
3. `summary.byExercise` + `logRows` — key by displayed id (consistent with baselines).
4. New `isExerciseSwapped(_:)` (true only when the exercise id changed); eyebrow uses it.
5. View wiring: reload current suggestion + reseed on `swaps` change (ActiveSetView);
   reload PR baselines on `swaps` change (ActiveWorkoutFlowView).
6. Minor: clear stale `chosenVariation` on replace-mode reselect (ExercisePickerSheet).

## Tests (TDD, ActiveWorkoutModelTests)
- suggestion follows the swapped exercise's history (nil→present after swap).
- PR count uses the swapped exercise's baseline (not the planned one).
- `isExerciseSwapped` false for variation-only, true for an exercise change.

Out of scope: eyebrow muscle-group following the swap (not requested); full History
sheet title/data (fixed in BAK-72).
