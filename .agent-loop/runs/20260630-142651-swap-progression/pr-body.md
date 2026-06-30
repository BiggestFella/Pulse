## What

After an in-workout swap, the in-session reads still used the **planned** exercise: the progression suggestion / stepper seed pre-filled from the planned exercise, and PR detection compared the swapped exercise's logged sets against the planned slot's baseline. Pre-existing since the original swap feature (PR #64); BAK-72 made it more visible.

Closes [BAK-81](https://linear.app/bakinglions/issue/BAK-81). Related: BAK-72 (#72).

## Fix

- `loadSuggestion` fetches history by `displayedExercise(forExercise:).id`. The set **prescription** (reps/type) intentionally stays on the planned slot — only history/identity follow the swap.
- `loadPRBaselines`, `summary.byExercise`, and `logRows` all key by the displayed exercise id, so a swapped slot's logged sets and its PR baseline share the same key.
- New `isExerciseSwapped(_:)` gates the "SWAPPED" eyebrow on an actual exercise change (not a variation-only swap).
- View wiring: `ActiveSetView` reloads the suggestion + re-seeds the stepper on a same-step `swaps` change; `ActiveWorkoutFlowView` re-baselines on `swaps` change.
- Minor (latent cruft from the issue): clear stale `chosenVariation` on a replace-mode reselect in `ExercisePickerSheet`.

## Tests

+3 in `ActiveWorkoutModelTests` (41/41), each verified to fail on the pre-fix code:
- `testSuggestionFollowsSwappedExerciseHistory` — suggestion appears only after swapping to the exercise that has history.
- `testPRBaselineFollowsSwappedExercise` — a light set on a swapped exercise with a high prior 1RM is not a PR (was wrongly counted before).
- `testIsExerciseSwappedDistinguishesVariationOnlyChange` — false for variation-only, true for an exercise change.

## Verification

- `build`: PASS. `test` (full suite): **PASS** — UI 79/79, unit tests incl. ActiveWorkoutModelTests 41/41, 0 failures.

## Risk

Medium. App sources under `Pulse/Features` only — no Core/Data, Supabase, migrations, auth, or CI. No irreversible outward actions.

## Out of scope (per the issue)

- Eyebrow muscle-group following the swap (not requested).
- In-session History sheet title/data (fixed in BAK-72).

🤖 Generated with [Claude Code](https://claude.com/claude-code)
