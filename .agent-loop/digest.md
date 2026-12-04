# dev-loop digest

Append-only log of merges and holds. Most recent first.

## 2026-12-04 — Dumbbell machine scope · BAK-353

Pulse uses **Load setup** for dumbbell variations and keeps their progression history separate from tagged machines. The fix also covers resumed sessions, tagged history and explicit set corrections. [Verification](runs/20261204-dumbbell-machine-scope/verification.md) · [BAK-353](https://linear.app/bakinglions/issue/BAK-353)

Revert the squash commit titled `BAK-353: Keep dumbbell sets separate from machine setups` to restore the prior client behavior.

## 2026-12-03 — Live workout controls · BAK-352

The set card uses one log action and the existing reps stepper. The replacement picker stages a movement before offering **Swap for today** and **Update saved workout**. Fresh-context review passed after the picker was bound to its original workout slot. [Verification](runs/20261203-live-workout-controls/verification.md) · [BAK-352](https://linear.app/bakinglions/issue/BAK-352)

Revert the squash commit whose title starts with `BAK-352:` to restore the former controls.

## 2026-12-02 — GitHub-hosted iOS CI · BAK-351

Pulse’s simulator checks now target GitHub’s standard macOS runner with Xcode 26.5. The database check runs on Ubuntu. Public device installs use Xcode on a paired Mac. A fresh reviewer and two independent reviewers passed the workflow after the registration helper was restricted to private repositories. [PR 88](https://github.com/ch-leon/Pulse/pull/88) · [Verification](runs/20261202-hosted-macos/verification.md) · [Hosted checks](https://github.com/ch-leon/Pulse/pull/88/checks)

Revert the workflow change after merge with `git revert "$(gh pr view 88 --repo ch-leon/Pulse --json mergeCommit --jq .mergeCommit.oid)"`. Repository visibility is a separate GitHub setting.

## 2026-12-02 — Flexible workouts — BAK-345 through BAK-350

[PR 87](https://github.com/ch-leon/Pulse/pull/87) delivers machine-specific logging, performed-position guidance, live editing, quick set entry, rolling schedules and an opt-in missed-day trial. Upper A remains first when planned. The change is high risk because it touches the session writer and Supabase. Three reviewers examined the integrated behavior and the fixes for account changes, offline replay, historical corrections and preview consent.

[Verification](runs/20261202-flexible-workouts/verification.md) records 910 strict unit tests and 99 UI tests passing locally, plus a fresh database replay. The hosted Supabase job passed. The separate GitHub macOS job was waiting for a registered runner at verification time. [PR checks](https://github.com/ch-leon/Pulse/pull/87/checks) track its status. The lifter’s field trial remains open in [BAK-350](https://linear.app/bakinglions/issue/BAK-350).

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

## 2026-07-13 — Review-backlog sweep: 39 audit tickets (PR #76) — HELD FOR HUMAN MERGE
- **What:** BAK-182…BAK-240 (every ticket from the 2026-07-06 full-repo audit), one commit
  per ticket on `claude/review-tickets-backlog-vy6xl3`: 3 urgent data-corruption fixes,
  10 high bugs (incl. @MainActor isolation, credential leak), 15 medium, design-token
  sweep (190 fonts), 8 SQL migrations (renumber + FK semantics + RLS ownership + indexes
  + constraints), CI hardening (fork-PR gate, migration/RLS gate, scoped retry), and 6
  features (rest notification, lb/kg, planned SetSpec weight, e1RM chart, offline read
  cache, watch HealthKit session). Also absorbed main's PR #75 via rebase.
- **Risk:** HIGH (supabase/, workflows, core/data, auth) ⇒ auto-merge requires the
  deep-review panel; panel not run this session ⇒ **merge held**, PR stays draft for Leon.
  Fresh-context review: no blocking findings (run artifacts:
  `.agent-loop/runs/2026-07-13-review-backlog-sweep/`). Follow-ups filed: BAK-262/263/264.
- **Checks:** migration apply-from-scratch PASS in CI; RLS smoke fixed in `2ba0057`
  (re-run pending); xcodebuild build/unit/UI pending on the Mac runner — nothing on this
  branch compiled locally (no toolchain).
- **Manual steps for Leon (outward actions, explicit yes/no each):**
  1. Rotate the dev Supabase password (BAK-203 — old builds shipped it in Info.plist).
  2. `supabase migration repair` (0013/0014 renames), then apply migrations 0013–0020.
  3. Hosted dashboard: disable public signup, raise min password length (BAK-225 parity).
  4. Runner hardening (BAK-186): ephemeral runner/dedicated user; require approval for
     all outside collaborators in repo Actions settings.
- **Revert:** the branch merges as one PR — `git revert -m 1 <merge-commit>` after merge,
  or close PR #76 unmerged; migrations are unapplied until step 2, so DB state is safe.

## 2026-07-26 — MERGED: custom exercises, variations and notes

**PR:** [#81](https://github.com/BAKERSLCB/Pulse/pull/81) · **squash:** `b22d1e3` · **risk:** high (`supabase/`, `pulse/core/data/`)

```bash
git revert b22d1e3
```

Users can create their own exercises, attach their own variations to any exercise
(curated catalog ones included), keep private per-user notes on any exercise, and
archive their custom exercises. Four entry points: builders' picker, Library create
chooser, exercise detail menu, active-workout swap sheet.

**Checks:** `build-test` pass, `migration-checks` pass (824 unit / 87 UI).
**Deep-review panel:** round 1 FAIL (6 blocking findings) → fixed → round 2 PASS,
all three lenses clear. Report: `.agent-loop/runs/20260726-custom-exercises/`.

### ✅ RESOLVED 2026-08-20: migration 0022 applied to the live project

Applied by Leon on 2026-08-20 together with 0023 — see the 2026-08-20 entry at
the end of this file. The historical note follows.

> ⚠️ WAS OUTSTANDING: migration 0022 is NOT applied to the live project

`apply_supabase_migration` is an `always_confirm` outward action. Leon chose
merge-first, apply-after. **Until `supabase/migrations/0022_custom_exercises.sql`
is pasted into the Supabase dashboard SQL editor, every catalog read fails** with
PostgREST's "Could not find column ... in the schema cache" — the exercise picker,
Library browse, swap sheet and exercise detail all fail to load. Additive and
idempotent; safe to re-run.

### What the panel caught that CI and eleven per-task reviews did not

- **Curated-catalog id squatting (critical).** Insert policies constrained `user_id`
  but not `id`, and the client sent `id` explicitly, while curated ids are publicly
  derivable (`uuid5(OID_NS, "pulse:exercise:<name>")`). Squat a future curated id →
  a hand-applied catalog migration silently skips it (`on conflict (id) do nothing`)
  → its variations attach to the attacker's private row → `on delete cascade`
  destroys curated rows for every user, bypassing RLS. Closed by BEFORE INSERT +
  BEFORE UPDATE triggers forcing server-generated, immutable ids on user-owned rows.
- **Archiving destroyed exercise names** in history, PRs *and* stats volume buckets.
- **Notes on curated exercises were unreachable**, and two tests encoded the bug.
- `workout_exercises`/`session_sets` never validated `exercise_id` ownership.

### Follow-ups to file

1. **No unarchive UI** — archiving is permanent; bites when an archived variation is
   a workout's only remaining choice.
2. **Lost-ack retry can duplicate a row.** Server-minted ids mean a retry after a
   commit whose response was lost inserts a second row. One archivable duplicate;
   inherent to closing the squatting hole without an idempotency key.
3. **`InMemoryStatsRepository`/`InMemoryPRRepository` read `store.exercises` directly**
   while the Supabase versions filter archived rows, so those two fixes have zero
   automated coverage.
4. **`build-test` is an unreliable gate.** Four consecutive failures were the
   self-hosted runner losing communication or wedging under load, never a test
   failure. Three runners share one Mac; the 19-minute UI job is the first casualty.

## 2026-08-20 — APPLIED: Supabase migrations 0022 + 0023 to the live project

Not a merge — a manual outward action, recorded here because two earlier entries
flagged it outstanding and the repo otherwise still reads as if it were.

- **What:** `supabase/migrations/0022_custom_exercises.sql` (custom exercises,
  variations, notes) and `supabase/migrations/0023_machines.sql` (machine tagging,
  BAK-311) pasted into the Supabase dashboard SQL editor and run, followed by
  `notify pgrst, 'reload schema';`. 0023 depends on 0022 — its `own_session_sets`
  policy reads `exercises.user_id` / `variations.user_id`, which 0022 adds.
- **Clears:** the 0022 OUTSTANDING note under the 2026-07-26 entry, and the
  OUTSTANDING note in `79d277a`'s commit body (PR #84) warning that every session
  save fails while 0023 is unapplied.
- **Confirmed by:** Leon, who ran the paste. Not machine-verified from this session —
  there is no psql/docker path to the live DB from here (see the repo's standing
  note on migration drift). To re-check from the dashboard:

  ```sql
  select to_regclass('public.machines') is not null as machines_table,
         exists (select 1 from information_schema.columns
                 where table_schema='public' and table_name='session_sets'
                   and column_name='machine_id') as sets_machine_id,
         exists (select 1 from information_schema.columns
                 where table_schema='public' and table_name='exercises'
                   and column_name='user_id') as exercises_user_id;
  ```

- **Still open:** migrations 0013–0020 and the `supabase migration repair` for the
  0013/0014 renames, listed as manual steps under the 2026-07-13 PR #76 entry, were
  not part of this apply and their state is unconfirmed. 0022/0023 do not depend on
  them.
- **Revert:** none offered. Both migrations are additive and idempotent; unwinding
  them means dropping `machines`, `session_sets.machine_id` and the 0022 columns by
  hand, which would destroy any data logged against them. Roll back only
  deliberately.

## 2026-08-20 — CLOSED (superseded, not merged): PR #82 History-sheet scroll fix

`fix(active): scroll the in-workout History sheet's set rows` — closed unmerged.
PR #84 (`79d277a`) had already landed the whole of it: the `ScrollView` +
`scrollBounceBehavior` fix, `history.header`, `LongHistoryRepository`, the
`-uiTestLongHistory` flag and `testHistorySheetScrollsThroughALongHistory` in its
final swipe-the-app form. Every remaining delta was a *reversion* of newer work —
it would have rolled the history mocks back from `recentSetGroups` to `recentSets`
and deleted `MockMachineRepository` and the BAK-310/311 coverage. BAK-312 is fixed
on `main`; no work lost.

**Undo:** `gh pr reopen 82` (branch `claude/history-display-cutoff-iso9m1` untouched).
