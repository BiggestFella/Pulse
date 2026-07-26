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
