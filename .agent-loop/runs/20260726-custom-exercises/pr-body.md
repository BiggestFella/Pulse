## What

> As a user I want to be able to create new exercises and variations.

The exercise catalog was a global curated table the app could not write to at all — `SupabaseExerciseRepository.saveExercise` threw `.notImplemented` and no insert/update/delete RLS policy existed. This adds:

- **Create your own exercises** — name, muscle group (one of the existing 7 targets), and variations.
- **Add your own variations to *any* exercise**, curated catalog ones included — e.g. a Smith-machine variation on the built-in Shoulder Press.
- **Private per-user notes on any exercise**, curated included.
- **Edit and archive** your custom exercises, and remove your variations.

Reachable from all four entry points: the builders' exercise picker, Library → Create, the exercise detail menu, and the active-workout swap sheet.

Spec: `docs/superpowers/specs/2026-07-26-custom-exercises-and-variations-design.md`
Plan: `docs/superpowers/plans/2026-07-26-custom-exercises-and-variations.md`

## ⚠️ Migration `0022` is NOT applied to the live project

Migrations do not auto-apply here. Until `supabase/migrations/0022_custom_exercises.sql` is pasted into the Supabase dashboard SQL editor, every catalog read fails with *"Could not find column ... in the schema cache"*. The SQL is additive and idempotent, so it is safe to run against the live database, and safe to re-run.

**This merge and that migration need to land together.**

## How it works

`exercises` and `variations` gain a nullable `user_id` — `null` means the curated global catalog, non-null means that user's own row — plus `archived_at`. Notes live in a new per-user `exercise_notes` table, because a user cannot write a curated row.

The payoff: custom exercises are *just more rows*, so `fetchCatalog`, `fetchExercises(muscleGroup:)`, `alternatives(for:)` and the embedded variations select all keep working unchanged. The picker, swap sheet, Library browse, targets filtering, PRs, stats and the Watch pick them up with no query changes.

**Deleting is archiving.** `workout_exercises.exercise_id` and `session_sets.exercise_id` are `references exercises(id)` with no ON DELETE action, so a logged exercise could never be hard-deleted anyway. Archiving hides it from pick lists while keeping history, PRs and stats correct.

## Reviewer attention

**The catalog tables stop being read-only.** Nine new RLS policies are the security boundary. Every write policy requires `user_id = (select auth.uid())`, so curated rows stay unwritable from the app; the variation and notes policies additionally require the parent exercise to be one the caller can see, which is what permits attaching a custom variation to a curated exercise.

The RLS smoke test grew 30 assertions, including the **ownership-hijack** case (`update exercises set user_id = me where user_id is null`) — the hole blocked only by `USING`, which the `WITH CHECK`-blocked cases cannot isolate. Note the UPDATE cases assert `if found then raise`, because RLS filters an UPDATE's `USING` clause silently rather than erroring.

**Resume-after-kill compatibility.** `Exercise`/`Variation` are persisted to disk inside `ActiveSessionSnapshot`, and adding non-optional `Codable` properties makes the synthesized decoder throw on older payloads — which would have killed in-progress-workout resume across an app update. Hand-written tolerant decoders avoid that, and avoid bumping `ActiveSessionSnapshot.currentVersion` (which would discard those snapshots outright). `variations` deliberately stays a *required* decode: it was never optional, so every historical payload has it, and widening it would defeat `FileActiveSessionStore`'s discard-on-corruption guard.

**Per-column upsert encoding.** PostgREST builds its `ON CONFLICT DO UPDATE` SET list from the payload keys, so an omitted key preserves a column and an explicit `null` clears it. `default_variation_id` and `equipment` are force-nulled, because clearing them is a real user edit; `archived_at` is omitted entirely, because it is owned by the archive methods — encoding it would have made "resurrect an archived exercise" the failure mode of an ordinary rename.

**Saving is a three-statement sequence, not one write.** `0019` constrains `exercises.(default_variation_id, id)` as an FK against `variations(id, exercise_id)`, so a default can only be set once that variation exists on that exercise. The new-exercise id is stable for the editor's lifetime so a retry after a partial failure upserts the same row instead of leaving an orphan per tap.

## Testing

- **812 unit tests, 0 failures** (763 before this branch)
- **87 UI tests, 0 failures** (80 before)
- `scripts/check-migration-versions.sh`, `scripts/check-design-tokens.sh` pass

Acceptance coverage for all five spec criteria in `PulseUITests/CustomExerciseFlowUITests.swift`, plus the swap-sheet entry point.

**Not verified locally:** `supabase db reset` + `scripts/ci-rls-smoke.sh` — the Supabase CLI is installed on the dev machine but Docker is not. CI's `migration-checks` job runs on `ubuntu-latest` and does execute them, so the RLS policies are genuinely enforced on this PR. Full detail in `.agent-loop/runs/20260726-custom-exercises/verification.md`.

## Follow-ups (not in this PR)

- **Unarchive UI** — the schema supports it (`archived_at` is nullable) but nothing exposes it, so an archived custom exercise is reachable only from history.
- Sharing custom exercises between users / promoting one into the curated catalog.
- Reordering or hiding curated variations.
- Tracking types (time/distance/bodyweight-only movements).

🤖 Generated with [Claude Code](https://claude.com/claude-code)
