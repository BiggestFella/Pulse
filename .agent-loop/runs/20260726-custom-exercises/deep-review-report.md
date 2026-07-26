# Deep review — PR #81, custom exercises and variations

**Risk class:** high (`supabase/`, `pulse/core/data/` — both `path_risk: high`)
**CI:** green (`build-test`, `migration-checks`)
**Panel verdict: FAIL — merge held.** All three reviewers returned `block`, independently.

| Reviewer | Verdict |
|---|---|
| correctness | block |
| security / risk | block |
| spec-faithfulness | block |

## Blocking findings

### S1 — Curated-catalog id squatting (most severe)

Before this PR, `exercises`/`variations` had **no INSERT policy**, so no client could place a row at a chosen primary key. `0022` adds insert policies that constrain `user_id` but say nothing about `id`, and the client sends `id` explicitly (`ExerciseWriteRow.id`).

The curated id space is publicly derivable — `uuid5(OID_NAMESPACE, "pulse:exercise:<name>")`. Reproduced independently from public data:

```
uuid5(6ba7b812-9dad-11d1-80b4-00c04fd430c8, "pulse:exercise:Leg Extension")
  → af17a626-0d98-50e1-896b-72061ad71bc0   == 0005_seed_exercise_catalog.sql:10
```

Chain: squat plausible future curated ids → a later hand-applied catalog migration silently skips them (**every seed uses `on conflict (id) do nothing`**) → its variations attach to the attacker's private exercise → `variations.exercise_id` is `on delete cascade` and `delete_own_exercises` permits the owner to delete, and the cascade runs as table owner **bypassing RLS** → curated rows destroyed for every user.

Note the spec specified `gen_random_uuid()` for custom rows; the implementation drifted to client-minted ids. That drift is the vulnerability.

### S2 — `workout_exercises` / `session_sets` never validate `exercise_id` ownership

Correct while the catalog was global; this PR makes those columns cross-tenant. A user can reference another user's private exercise, and the NO ACTION FK then permanently blocks that user's account deletion. Not practically exploitable today (needs the victim's random v4 id), but it is exactly the class `0016` was written to eliminate, and `0022` is the migration that creates the exposure.

### S3 — Smoke test cannot catch S1

Every attack insert lets Postgres default the `id`, so the caller-chosen-id dimension is never exercised. Also missing: a private child under a **curated** parent (the headline feature's leak path), both UPDATE `WITH CHECK` `exists` clauses (deleting either still passes all ~30 assertions), and any cascade test.

### C1 — Archiving destroys the exercise name in history and PRs

`SessionDetailModel` and `PersonalRecordsModel` resolve names solely from `fetchCatalog()`, which now excludes archived rows. Verified by execution: a logged `Belt Squat` renders as **"Exercise"** after archiving, and PRs also lose their muscle-filter bucket. Directly contradicts spec decision 4 ("all logged sets, PRs and stats stay intact and correct") and the `fetchExercise(id:)` escape hatch built for this. Permanent for the user — there is no unarchive UI.

### C2 — A part-failed `.create` strands variations the user then deleted

`loadedVariationIDs` is `[]` for `.create`, so the removal diff re-sends the *loaded* state rather than the intended one. Create with two variations → save fails at the notes step (variations already persisted) → user trashes both → Save succeeds and reports success, with both variations still live.

### P1 — Notes on a curated exercise are unreachable

Spec decision 3 ("notes on any exercise, curated included") is implemented at every layer and then blocked by `canSave`: for a curated exercise the only reachable intent is `.addVariation`, which requires a non-blank variation. Annotating the built-in Shoulder Press forces you to invent a variation that then pollutes every pick list. Save sits dead with no explanation.

The tests conceal it: `testNotesOnlyEditOnACuratedExercise` adds a variation, and the UI test comments the constraint rather than escalating it. AC4 is green and proves nothing about decision 3.

### P2 — "Delete means archive" is half-applied for variations

`selectableVariations` is applied in 2 surfaces. Still unfiltered: the builder's Change-variation menu, `SetEditorSheet`, and `LibraryModel`'s "N variations" count — the last being literally the "Library browse" the spec names.

## Also fixed in the same round

- `archiveRemovedVariations` lacks the `isCustom` guard its two siblings carry.
- `enable row level security` on `exercise_notes` moved adjacent to its `create table` (defensive; the dashboard batch is atomic in practice).

## Sequencing

`0022` has never been applied to the live project, so all SQL fixes go into `0022` itself rather than a second hand-applied migration.

---

# Round 2 — panel re-run on the fixes

**Panel verdict: PASS.** All three lenses cleared independently.

| Reviewer | Verdict | Basis |
|---|---|---|
| spec-faithfulness | clear | read-only |
| security / risk | clear | read-only + 4 passing CI `migration-checks` runs against real Postgres |
| correctness | clear | read-only (see limitation below) |

## Security — eleven attack paths ruled out

Squatting is closed on INSERT and UPDATE for both tables. Paths tried and defeated: plain INSERT at a derivable curated id; INSERT with `user_id = null` to dodge the mint condition (rejected by the insert policy's `WITH CHECK`); INSERT impersonating a victim's `user_id`; `ON CONFLICT DO UPDATE` reusing an owned id (updates in place, no fork); `ignoreDuplicates` (arbitration runs against the post-mint id); a multi-row batch using an earlier row as an anchor; UPDATE relocation (raises); two-step disown-then-relocate (first step rejected); re-parenting a variation or note onto another user's exercise; referencing another user's exercise from `workout_exercises`/`session_sets`.

The destructive step of the original chain is moot: deleting an owned exercise no longer touches curated variations, asserted in the smoke test.

All four new trigger functions are `SECURITY INVOKER` with `set search_path = ''`; being trigger-typed they cannot be invoked directly regardless of grants. The `own_workout_exercises` / `own_session_sets` `USING` clauses are byte-identical to the originals in `0017`, with reference checks appended to `WITH CHECK` only.

## Correctness — one non-blocking regression found, worth a follow-up

**Lost-ack retry can duplicate a row on first insert.** The retry design assumes a failed write means nothing committed. If a first-ever INSERT commits server-side but the client never sees the response (timeout after commit, not a clean error), `adopt()` never fires, so a user-initiated retry resends the same client id — which no longer matches any row the caller owns, because the real row carries a server-minted id. The trigger mints again and a second row is inserted.

Before this PR, client-minted ids made that retry idempotent. This is inherent to closing S1 without an idempotency key. Impact: one duplicate custom exercise, user-correctable by archiving; no data loss, no security exposure; only ever on a row's first insert, since every subsequent write targets an adopted id. **File as a backlog issue.**

## Correction to an earlier claim in this report

Round 1 recorded that "no mock-backed unit test could ever have caught C1". That is **too broad**. `InMemoryExerciseRepository.fetchCatalog()` *does* filter `archivedAt == nil`, matching the live repository, so the two **model-level** readers (`SessionDetailModel`, `PersonalRecordsModel`) are testable against the mock — and the new tests do catch a revert there.

The asymmetry is real but narrower: `InMemoryStatsRepository` and `InMemoryPRRepository` read `store.exercises` directly and never called `fetchCatalog()`, so they never had the bug and cannot validate the Supabase-side fix either way. **`SupabaseStatsRepository.volumeByMuscle` and `SupabasePRRepository.loadInputs` therefore have zero automated coverage** — their correctness rests on reading a four-line change, not on execution.

## Known coverage gaps, accepted

- The `WorkoutBuilderView` and `SetEditorSheet` variation-choice wiring is verified by reading only — no ViewInspector or snapshot harness exists, and no UI test drives those menus post-archive. The shared `ExercisePickerLogic` helper *is* tested.
- `testSupersetTitleKeepsBothMembersAfterOneIsArchived` does not isolate the `compactMap`→`map` change: with `fetchExercises(ids:)` resolving every id, reverting to `compactMap` would leave it passing. The defensive fallback is untested.
- `FlakyExerciseRepository.mintsServerIDs` models the INSERT mint but not UPDATE-time id immutability. Inert today — no call site sends a changed id — but it would silently permit a future relocation the live DB rejects.
- Round 2 was conducted read-only to stop starving the CI runner, so no reviewer mutation-tested. The implementer did, and reported which mutations killed which tests.
