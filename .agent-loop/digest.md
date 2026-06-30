# dev-loop digest

Append-only log of merges and holds. Most recent first.

---

## 2026-06-30 — MERGED — BAK-81 progression suggestion & PR baseline follow a swapped exercise (PR #74)

- **Run:** `20260630-142651-swap-progression`
- **PR:** https://github.com/BAKERSLCB/Pulse/pull/74 — squash-merged as `fe6f870`, branch deleted.
- **Gate:** `MERGE_ALLOWED medium_risk_checks_passed_review_passed`
- **Summary:** After an in-workout swap, the suggestion/stepper seed and PR baseline used the planned slot. Now `loadSuggestion`/`loadPRBaselines`/`summary.byExercise`/`logRows` key by `displayedExercise(forExercise:).id`; new `isExerciseSwapped(_:)` gates the SWAPPED eyebrow on an actual exercise change; `ActiveSetView` reloads suggestion + re-seeds on swap, `ActiveWorkoutFlowView` re-baselines on swap; minor `ExercisePickerSheet` chosenVariation cleanup.
- **Checks:** `build` PASS. `test` PASS — UI 79/79, unit incl. ActiveWorkoutModelTests 41/41 (+3 new, each verified to fail pre-fix), 0 failures.
- **Risk:** medium (Pulse/Features only; no core/data/supabase/CI). No irreversible outward actions.
- **Fresh-context review:** PASS — no blocking findings (standards / spec / risk / test).
- **Linear:** BAK-81 → Done.
- **Revert:** `git revert fe6f870` (then `xcodegen generate`).

## 2026-06-30 — MERGED — BAK-70 Tempo XCUITest coverage + BAK-88 PlanTab date-fix (PR #73)

- **Run:** `20260630-055857-tempo-uitests`
- **PR:** https://github.com/BAKERSLCB/Pulse/pull/73 — squash-merged as `994d115`, branch deleted.
- **Gate:** `MERGE_ALLOWED low_risk_checks_passed_review_passed`
- **Summary:** `PulseUITests/TempoUITests` (builder capture, live cue, plan-side chip) + seeded SampleData tempo fixture; two production fixes the tests exposed (`SetEditorSheet` `.contentShape` tap-target + nested-sheet placement; `TempoPickerSheet` stepper id). Also fixes BAK-88: `PlanTabTests.pickableDay` month-end fallback now lands on a non-"done" day so the schedule sheet renders pick/rest.
- **Checks:** `build` PASS. `test` PASS — 563 unit + full UI suite green (0 failures) after the BAK-88 fix. All 6 new tempo tests pass.
- **Risk:** low (gate). No irreversible outward actions.
- **Fresh-context review:** PASS — no blocking findings (standards / spec / risk / test).
- **Linear:** BAK-70 → Done, BAK-88 → Done.
- **Revert:** `git revert 994d115` (then `xcodegen generate`).

---

## 2026-06-30 — HELD (superseded by the MERGED entry above) — BAK-70 Tempo XCUITest coverage (PR #73)

- **Run:** `20260630-055857-tempo-uitests`
- **PR:** https://github.com/BAKERSLCB/Pulse/pull/73 (branch `feature/bak-70-tempo-uitests`, not merged)
- **Gate:** `MERGE_BLOCKED checks_failed`
- **Summary:** Adds `PulseUITests/TempoUITests` (builder capture, live cue, plan-side chip) + a seeded SampleData tempo fixture, plus two production fixes the tests exposed (`SetEditorSheet` tap-target/`contentShape` + nested-sheet placement; `TempoPickerSheet` stepper id placement).
- **Checks:** `build` PASS. `test` FAILED — 563/563 unit pass, 80/81 UI pass; the sole failure is `PlanTabTests.testAssignFromPickerClosesSheet`, a **pre-existing date-fragility flake reproduced on clean `main` @ ebbce22** (filed [BAK-88](https://linear.app/bakinglions/issue/BAK-88), linked [BAK-66](https://linear.app/bakinglions/issue/BAK-66)). All 6 new tempo tests pass.
- **Risk:** path-substring match flags high (`Pulse/Core/Data/Mock/SampleData.swift` vs `pulse/core/data/`), but it's a mock fixture — effective risk low. No irreversible outward actions.
- **Fresh-context review:** PASS — no blocking findings on standards / spec / risk / test.
- **Why held:** the required `test` check is red. The red is an unrelated, pre-existing flake (reds `main` too today), not this change. Not auto-merging per the no-red-CI norm. Awaiting Leon's call on how to unblock (see session).
- **Revert:** nothing merged — no revert needed. To drop the work: `git push origin --delete feature/bak-70-tempo-uitests` and close PR #73.
