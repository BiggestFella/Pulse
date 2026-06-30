# dev-loop digest

Append-only log of merges and holds. Most recent first.

---

## 2026-06-30 — HELD — BAK-70 Tempo XCUITest coverage (PR #73)

- **Run:** `20260630-055857-tempo-uitests`
- **PR:** https://github.com/BAKERSLCB/Pulse/pull/73 (branch `feature/bak-70-tempo-uitests`, not merged)
- **Gate:** `MERGE_BLOCKED checks_failed`
- **Summary:** Adds `PulseUITests/TempoUITests` (builder capture, live cue, plan-side chip) + a seeded SampleData tempo fixture, plus two production fixes the tests exposed (`SetEditorSheet` tap-target/`contentShape` + nested-sheet placement; `TempoPickerSheet` stepper id placement).
- **Checks:** `build` PASS. `test` FAILED — 563/563 unit pass, 80/81 UI pass; the sole failure is `PlanTabTests.testAssignFromPickerClosesSheet`, a **pre-existing date-fragility flake reproduced on clean `main` @ ebbce22** (filed [BAK-88](https://linear.app/bakinglions/issue/BAK-88), linked [BAK-66](https://linear.app/bakinglions/issue/BAK-66)). All 6 new tempo tests pass.
- **Risk:** path-substring match flags high (`Pulse/Core/Data/Mock/SampleData.swift` vs `pulse/core/data/`), but it's a mock fixture — effective risk low. No irreversible outward actions.
- **Fresh-context review:** PASS — no blocking findings on standards / spec / risk / test.
- **Why held:** the required `test` check is red. The red is an unrelated, pre-existing flake (reds `main` too today), not this change. Not auto-merging per the no-red-CI norm. Awaiting Leon's call on how to unblock (see session).
- **Revert:** nothing merged — no revert needed. To drop the work: `git push origin --delete feature/bak-70-tempo-uitests` and close PR #73.
