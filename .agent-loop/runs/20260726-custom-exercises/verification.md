# Verification — custom exercises and variations

**Branch:** `feature/custom-exercises-and-variations`
**Head:** `3f22d78`
**Base:** `main` (0 commits behind at verification time)
**Simulator:** `0CE55E56-3719-4789-AC61-AA988966AD3D` (via `scripts/select-simulator.sh`, same selection CI uses)

## Required checks (`.agent-loop/checks.yml`)

| Check | Result | Observed |
|---|---|---|
| `build` | PASS | `** TEST BUILD SUCCEEDED **` |
| `unit-test` | PASS | `Executed 812 tests, with 0 failures (0 unexpected)` |
| `ui-test` | PASS | `Executed 87 tests, with 0 failures (0 unexpected)` in 1164s |
| `migrations` | **PARTIAL — see below** | `check-migration-versions.sh` PASS, `check-design-tokens.sh` PASS |

Baselines before this branch: 763 unit tests, 80 UI tests. This branch adds 49 unit tests and 7 UI tests.

## The migrations check is only half-verified locally

`scripts/check-migration-versions.sh` and `scripts/check-design-tokens.sh` both pass locally and are recorded above.

The other half — `supabase start && supabase db reset && scripts/ci-rls-smoke.sh` — **could not be run on this machine: the Supabase CLI is installed but Docker is not.** No attempt was made to install it.

This is not a coverage hole in the PR, because CI's `migration-checks` job runs on `ubuntu-latest` (`.github/workflows/ci.yml:23`), where Docker is available, and does execute all three steps. The migration is therefore replayed from scratch and the RLS smoke test executed for real — on the PR, not on this laptop.

Because nothing local executed the SQL, `0022_custom_exercises.sql` and the new `ci-rls-smoke.sql` cases were additionally verified by inspection against a written checklist (`(select auth.uid())` per 0017; every write policy requiring `user_id = (select auth.uid())` so curated rows stay unwritable; visible-parent `exists` clauses on the variation and notes policies; `if found then raise` on UPDATE cases, since RLS filters an UPDATE's `USING` silently; idempotent DDL throughout).

## RLS smoke coverage added

30 assertions total. Beyond the cross-user read/write isolation the file already had for sessions/workouts/folders, this branch adds, for `exercises`, `variations` and `exercise_notes`:

- curated catalog still readable; own rows readable; another user's rows never readable
- a user cannot insert a row owned by another user, nor a curated (unowned) row
- a user cannot edit, archive or **claim** a curated row (`update ... set user_id = me where user_id is null` — the case blocked only by `USING`, which the `WITH CHECK`-blocked cases cannot isolate)
- a user **may** attach their own variation to a curated exercise, and note a curated exercise — both asserted positively, so an over-tightened policy fails loudly
- a user cannot update or delete another user's variations, or delete their notes
- a user can read back their own note (exercises `USING`, not just `WITH CHECK`)

## Not verified anywhere

- **Live database behaviour.** `0022` has not been applied to the live Supabase project — that is an `always_confirm` outward action awaiting Leon's yes/no. Until it is applied, catalog reads on `main` would fail with PostgREST's "Could not find column ... in the schema cache".
- **On-device.** Not built or installed on hardware; simulator only.
