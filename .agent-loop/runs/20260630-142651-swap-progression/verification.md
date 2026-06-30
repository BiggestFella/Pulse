# Verification — BAK-81 (progression suggestion & PR baseline follow a swapped exercise)

Destination: `platform=iOS Simulator,name=iPhone 17` (iOS 26.5). Commands per `.agent-loop/checks.yml`.

## build (required) — PASS
`xcodegen generate && xcodebuild ... build-for-testing` → TEST BUILD SUCCEEDED.

## Unit tests — ActiveWorkoutModelTests: 41/41 PASS (was 38; +3 new)
New tests (encode the regression; verified to pass on the fix):
- `testSuggestionFollowsSwappedExerciseHistory` — planned bench has no history → no
  suggestion; after swapping to an exercise that DOES have met-target history, the
  suggestion appears and seeds the stepper (62.5 = 60 + increment). On the old code
  `loadSuggestion` fetched the planned id's (empty) history → suggestion stayed nil.
- `testPRBaselineFollowsSwappedExercise` — a light logged set on a swapped-in exercise
  with a high prior est-1RM (~84) is NOT a PR (`prCount == 0`). On the old code the
  baseline + summary keyed by the planned id, so the swapped set was compared against
  the planned slot's empty baseline → wrongly counted as a PR (`prCount == 1`).
- `testIsExerciseSwappedDistinguishesVariationOnlyChange` — `isExerciseSwapped` is
  false for a variation-only swap (same exercise id), true for an exercise change.
  (`isExerciseSwapped` didn't exist before — this is the new eyebrow gate.)
No regressions in the existing swap/suggestion/PR tests (testSwap*, testProgression*,
testPRCountUsesHistoryBaseline, etc.).

## test (required, full suite) — PASS
`xcodebuild ... -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 3 test-without-building`
→ exit 0. UI suite **79/79, 0 failures**; unit tests (incl. ActiveWorkoutModelTests
41/41) all pass; no failing tests. Branch is off `main` @ 3836447 (carries the BAK-88
PlanTab date fix), so the prior month-end flake did not recur.
(First attempt was interrupted by a session restart — `BUILD INTERRUPTED`, no failures
in the partial run; re-run completed green.)

## Changes
Model (`ActiveWorkoutModel`):
- `loadSuggestion` fetches history by `displayedExercise(forExercise:).id`.
- `loadPRBaselines` keys baselines by the displayed exercise id.
- `summary.byExercise` + `logRows` baseline key by the displayed exercise id (consistent
  with the baseline) so a swapped set's PR is judged correctly.
- New `isExerciseSwapped(_:)` — true only when the exercise id changed.

View:
- `ActiveSetView` eyebrow uses `isExerciseSwapped`; reloads the suggestion + re-seeds the
  stepper on a same-step `swaps` change.
- `ActiveWorkoutFlowView` reloads PR baselines on `swaps` change.

Minor (`ExercisePickerSheet`): clear stale `chosenVariation` on a replace-mode reselect
(latent cruft from the issue).

## Out of scope (noted in the issue)
- Eyebrow muscle-group following the swap (not requested).
- In-session History sheet title/data (fixed in BAK-72).
