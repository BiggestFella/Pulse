# Custom Exercises & Variations — Spec

**Date:** 2026-07-26
**Status:** Draft — awaiting approval
**Linear:** _to be filed_
**Related:** Extends the exercise catalog seeded in
`supabase/migrations/0005_seed_exercise_catalog.sql` / `0006_catalog_additions.sql`.
Reuses the builders' picker (`2026-06-13-targets-exercise-picker-design.md`) and
the unified swap sheet (`2026-06-29-in-workout-variation-swap-spec.md`). Follows
the reference-ownership RLS pattern from `0016_rls_reference_ownership.sql` and
the history-outlives-templates precedent from `0015_sessions_outlive_workouts.sql`.

## User story

> As a user I want to be able to create new exercises and variations.

The gym has a machine the curated catalog doesn't list, or lists the movement but
not the specific piece of equipment. Today the user is stuck: the catalog is
global, curated server-side, and the app cannot write to it at all —
`SupabaseExerciseRepository.saveExercise` throws `RepositoryError.notImplemented`
and no insert/update/delete RLS policy exists on `exercises` or `variations`
(`0018_catalog_read_to_authenticated.sql`).

## Goal

Let a user create, edit and archive their own exercises; attach their own
variations to **any** exercise (curated or their own); and keep private setup
notes on any exercise. Custom entries behave identically to curated ones
everywhere they already appear — picker, swap sheet, Library browse, targets
filtering, history, PRs, stats, Watch.

## Confirmed product decisions

1. **Full CRUD on custom exercises** — create with name, muscle group and an
   optional list of variations; edit; archive.
2. **Custom variations on curated exercises** — e.g. add *Smith machine* to the
   curated *Shoulder Press*. The curated exercise row itself stays untouched.
3. **Notes on any exercise**, curated included — private, per-user free text for
   setup cues ("seat pin 4, pronated grip").
4. **Delete means archive.** An archived exercise/variation disappears from pick
   lists and Library browse, but existing workouts still reference it and all
   logged sets, PRs and stats stay intact and correct.
5. **Four entry points**, one shared editor: builders' exercise picker, Library
   create chooser, exercise detail screen, active-workout swap sheet.
6. **No tracking type** (reps+weight vs time vs distance). `SetSpec`, the logger,
   PRs, stats and volume formatting all assume reps+weight; changing that is its
   own story. Custom exercises are reps+weight like every other exercise.
7. **Muscle group is one of the existing 7 `MuscleGroup` cases** (Legs, Chest,
   Back, Shoulders, Biceps, Triceps, Other) — no free-text groups, so workout
   targets filtering and picker sectioning keep working unchanged.
8. **No creation on the Watch.** `PulseWatch` reads the catalog through the same
   repositories, so custom exercises appear there automatically; the editor is
   iPhone-only.

## Out of scope (file as follow-up backlog issues)

- **Unarchive.** The schema supports it (`archived_at` is nullable), but no UI
  exposes it. An archived custom exercise remains reachable only from history.
- **Sharing custom exercises** between users or promoting one into the curated
  catalog.
- **Reordering or hiding curated variations** on a curated exercise.
- **Tracking types** (time/distance/bodyweight-only movements).

## Architecture

### Chosen approach: user-scoped rows in the existing catalog tables

`exercises` and `variations` gain a nullable `user_id`. `null` means the curated
global catalog; non-null means that user's own row. RLS widens select to
`user_id is null or user_id = auth.uid()` and adds insert/update/delete gated to
`user_id = auth.uid()`, so curated rows stay unwritable from the app.

Custom exercises are then *just more rows*: `fetchCatalog`,
`fetchExercises(muscleGroup:)`, `alternatives(for:)` and the embedded
`variations!variations_exercise_id_fkey(*)` select keep working unchanged, so the
picker, swap sheet, Library browse, targets filter, PRs and stats pick them up
with no query changes. It matches how `folders` and `programs` are already
user-scoped, and a user-owned `variations` row pointing at a curated
`exercises` row is exactly what decision 2 needs.

The cost is that a previously read-only global table now holds user data, so the
`WITH CHECK` clauses must be airtight — an insert must not be able to set
`user_id` to `null` or to another user's id. `0016_rls_reference_ownership.sql`
establishes the pattern.

### Approaches considered and rejected

**Separate `custom_exercises` / `custom_variations` tables.** Keeps the curated
catalog literally read-only, but `workout_exercises.exercise_id` and
`session_sets.exercise_id` FK into `exercises`, so every reference site would
need XOR dual columns or a polymorphic id — poisoning every read query, row
struct, PR calculation and stats query. Large cost; the only gain is table-level
purity that RLS already provides.

**Device-local custom exercises.** Not viable. Those same FKs mean a workout
referencing a local-only exercise cannot be inserted at all, and it would never
reach the Watch.

## Data model

### Migration `0022_custom_exercises.sql`

(`0021` is taken by `0021_leg_curl_seated_lying.sql`, merged in
[#79](https://github.com/BAKERSLCB/Pulse/pull/79).)

```sql
alter table exercises
  add column if not exists user_id uuid references auth.users(id) on delete cascade,
  add column if not exists archived_at timestamptz;

alter table variations
  add column if not exists user_id uuid references auth.users(id) on delete cascade,
  add column if not exists archived_at timestamptz;

create table if not exists exercise_notes (
  user_id uuid not null references auth.users(id) on delete cascade,
  exercise_id uuid not null references exercises(id) on delete cascade,
  text text not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, exercise_id)
);
```

Plus an index on `exercises(user_id)` and `variations(user_id)` for the
select-policy predicate.

Additive only: existing rows get `user_id = null` / `archived_at = null` and
behave exactly as before. Written as idempotent SQL so it can be pasted into the
Supabase dashboard SQL editor — migrations do not auto-apply to the live project.

### RLS

`exercises`:

- `read_exercises` (select, to authenticated) — `using (user_id is null or user_id = (select auth.uid()))`
- `insert_own_exercises` — `with check (user_id = (select auth.uid()))`
- `update_own_exercises` — `using (user_id = (select auth.uid()))` and the same
  `with check`, so a row cannot be updated *into* or *out of* ownership.
- `delete_own_exercises` — `using (user_id = (select auth.uid()))`. Retained for
  completeness even though the app archives rather than deletes.

`variations`: the same four policies, and the insert/update `WITH CHECK`
additionally requires `exercise_id` to point at an exercise the user can see:

```sql
and exists (select 1 from exercises e
            where e.id = exercise_id
              and (e.user_id is null or e.user_id = (select auth.uid())))
```

`exercise_notes`: one own-row `for all` policy — `using ((select auth.uid()) = user_id)`,
`with check ((select auth.uid()) = user_id and exists (select 1 from exercises e
where e.id = exercise_id and (e.user_id is null or e.user_id = (select auth.uid()))))`.

All policies use `(select auth.uid())` so Postgres evaluates it once per
statement, per `0017_indexes_and_rls_initplan.sql`.

Curated ids stay on the deterministic uuid5 scheme; custom rows use
`gen_random_uuid()`, so there is no collision risk.

### Domain models

```swift
struct Variation {
    var id = UUID()
    var name: String
    var equipment: String?
    var isCustom: Bool = false
    var archivedAt: Date? = nil
}

struct Exercise {
    var id = UUID()
    var name: String
    var muscleGroup: String
    var variations: [Variation]
    var defaultVariationID: Variation.ID?
    var isCustom: Bool = false
    var archivedAt: Date? = nil
    var notes: String? = nil
}
```

`isCustom` is derived on decode from `user_id != nil` — the `user_id` itself is
never surfaced to the domain layer. Defaults keep every existing initialiser call
site compiling unchanged.

`defaultVariationID` lives on the `exercises` row, so a user cannot change the
default variation of a *curated* exercise (they don't own that row). Their custom
variation simply joins the list as a selectable option. This is accepted
behaviour, not a bug.

## Repository layer

`ExerciseRepository` gains four methods, and `saveExercise` stops throwing:

```swift
func saveExercise(_ exercise: Exercise) async throws -> Exercise
func archiveExercise(id: Exercise.ID) async throws
func saveVariation(_ v: Variation, exerciseID: Exercise.ID) async throws -> Variation
func archiveVariation(id: Variation.ID) async throws
func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws
```

- `saveExercise` inserts or updates one owned `exercises` row (name, muscle
  group, `default_variation_id`), stamping `user_id` from the current session. It
  does **not** diff nested variations; variation writes go through
  `saveVariation` / `archiveVariation` so each is one explicit statement.
  Creating an exercise that has variations is therefore a sequence in
  `ExerciseEditorModel`: `saveExercise` first (to obtain the exercise id), then
  one `saveVariation` per row, then — only if a default was chosen — a second
  `saveExercise` carrying `defaultVariationID`, which needs the persisted
  variation id. The two-step is not merely convenient — it is **required** by
  `0019_value_constraints_and_catalog_integrity.sql`, which constrains
  `exercises.(default_variation_id, id)` as an FK against
  `variations(id, exercise_id)`, so a default can only ever be set to a variation
  that already exists on that same exercise. A failure part-way leaves a valid
  exercise with fewer variations
  than intended; the editor reports it and the user can retry from the detail
  screen. No client-side transaction is available through PostgREST and the
  partial state is harmless, so this is accepted rather than worked around.
- `saveVariation` is valid against a curated exercise — that is decision 2.
- `saveNotes` upserts `exercise_notes` on its composite primary key. An empty
  string after trimming deletes the row.
- Archive methods set `archived_at = now()`, and are the **only** writers of that
  column. No save path may clear it — there is no un-archive story, and
  `Exercise.archivedAt` defaults to `nil`, so a save that wrote the column would
  make "resurrect an archived exercise" the failure mode of an ordinary rename.
  They throw `.notFound` when no row the caller owns matches, since an RLS-filtered
  `UPDATE` silently affects zero rows rather than erroring.

**Notes need no second round-trip and no second repository.** `exercise_notes`
has an FK to `exercises`, so the existing embedded select just gains a relation:

```
select("*,variations!variations_exercise_id_fkey(*),exercise_notes(text)")
```

RLS means the embed yields the caller's row or nothing, which decodes straight
into `Exercise.notes`.

**Variation ordering.** The embed is currently unordered — `variations` has no
`order` column and the select applies no sort, so `ExerciseRow.toModel()` returns
whatever order PostgREST produced. A newly created custom variation would land in
an arbitrary position in the picker's variation menu. The embedded select
therefore gains `.order("name", referencedTable: "variations")`, making the menu
stable and sorting custom variations in by name alongside curated ones. This is a
small, in-scope correction to existing behaviour, not new functionality.

**Archived filtering:**

- `fetchCatalog`, `fetchExercises(muscleGroup:)`, `alternatives(for:)` add
  `.is("archived_at", value: nil)`.
- `fetchExercise(id:)` deliberately does **not** filter, so an archived exercise
  still opens from history and from a workout that references it.
- Archived *variations* come back in the embed and are filtered at the picker
  layer, so a workout prescribing an archived variation still renders its name.

`InMemoryExerciseRepository` mirrors all of the above against `MockStore`.
`SampleData` gains one custom exercise (with a variation and notes) so previews,
unit tests and UI tests have a custom row to work against.

The exercise catalog is not part of `CachedReadRepositories`, so there is no
offline-cache work in this story.

## UI

One new feature folder, `Pulse/Features/ExerciseEditor/`, holding
`ExerciseEditorView.swift` and `@Observable ExerciseEditorModel.swift`. The
editor is parameterised by intent:

```swift
enum ExerciseEditorIntent {
    case create(prefillName: String?, prefillMuscle: MuscleGroup?)
    case edit(Exercise)
    case addVariation(to: Exercise)
}
```

**Removing a variation archives it.** Trashing a variation row that already exists
server-side must call `archiveVariation` — dropping it from the draft list is not
enough, since `saveExercise` deliberately does not diff nested variations. The save
order is: exercise row → `saveVariation` per remaining draft → the default →
`archiveVariation` for every loaded variation no longer in the list. Archiving last,
and after the default is written, means a removed variation that *was* the default
gets repointed (or the default explicitly cleared) while it is still unarchived. An
archive can never violate the `0019` FK (it deletes nothing), but a default pointing
at an archived variation resolves to nothing in the picker.

**Clearing a default must persist.** Un-setting the default — tapping the filled
star, or removing the row that held it — writes `default_variation_id = null`, which
is exactly why that column is force-nulled in the write row rather than omitted. A
model that treats "no default chosen" identically to "nothing persisted yet" cannot
express this; it needs a third state.

**Fields:** name (`TextField`); muscle group as the existing 7 `PillChip`s;
a variations list where each row is name + optional equipment, with one row
tappable as the default; notes as a multi-line field. All spacing and colour from
`Theme` tokens.

**Validation:** name must be non-empty after trimming; save is disabled
otherwise. On a near-duplicate name — case- and whitespace-insensitive match
against the loaded catalog — the editor shows an inline warning ("Bench Press
already exists") but still allows the save, since a genuinely different machine
can legitimately share a name. The warning is text only — a tap-through to the
matched exercise would mean navigating out of a modal sheet, which is
disproportionate to confirming a name the user can already read.

A failed save surfaces inline in the editor and the **Save button is the retry**;
input is never discarded. (This differs from the picker's separate `picker-retry`
control, which retries a *load* — there is nothing to preserve there.)

**Entry points:**

1. **Builders' exercise picker** (`ExercisePickerSheet`) — a "Can't find it?
   Create exercise" row at the end of the list, prefilled with the current
   `search` text as the name and the active muscle filter as the group. On save
   the new exercise appears in the list already selected, so the user keeps
   building without re-finding it.
2. **Library create chooser** (`CreateChooserSheet`) — a 4th "Exercise" option
   alongside Workout / Routine / Folder, routing through a new
   `LibraryRoute.exerciseCreate` (marker `builder:exercise`). On save it pushes
   `.exerciseDetail(id:)`.
3. **Exercise detail** (`ExerciseDetailView`) — "Add variation" and notes editing
   for *any* exercise; Edit and Archive shown only when `isCustom`.
4. **Active-workout swap sheet** (`SwapSheet`) — the same create row; the newly
   created exercise becomes the swap target immediately.

Custom rows carry a small "Custom" marker in Library's browse list and in the
picker so the two kinds are distinguishable.

Library needs no new screen: `LibraryView` already renders a "BROWSE EXERCISES →"
section grouped by muscle whose rows push `.exerciseDetail(id:)`, so custom
exercises gain browsability and a management home as soon as `fetchCatalog`
returns them.

## Error handling

- Save failures surface inline in the editor and the Save button doubles as the
  retry. The sheet stays open with the user's input intact — a failed write never
  discards typing.
- Creating an exercise with variations is a multi-statement sequence (see the
  repository section), and PostgREST offers no client-side transaction. A failure
  part-way leaves a valid exercise with fewer variations than intended; the editor
  reports it and the user can finish from the detail screen. The partial state is
  harmless, so this is accepted rather than worked around.
- The editor writes through the repository only; no view or model touches
  Supabase directly.
- A duplicate-name warning is never an error — it does not block save.
- If a `saveVariation` against a curated exercise is rejected by RLS (should be
  impossible given the policies above), the editor reports the failure rather
  than silently dropping the variation.

## Testing

**Unit — `ExerciseEditorModel`:** name trimming and empty-name save gating;
duplicate detection across case and whitespace; adding and removing variations;
choosing the default variation; notes trimmed-empty clears; archive marks state;
save failure keeps input and surfaces an error, and a failure part-way through a
create-with-variations sequence reports without discarding input.

(There is no variation reordering: `variations` has no `order` column and this
story does not add one. See the repository section for how variation ordering is
made deterministic.)

**Unit — `InMemoryExerciseRepository`:** each new method; archived exercises
excluded from `fetchCatalog` / `fetchExercises(muscleGroup:)` / `alternatives`
but still returned by `fetchExercise(id:)`; archived variations still present in
the embed.

**Acceptance / UI:**

1. Create from the builders' picker → the exercise lands in the builder already
   selected, prefilled from the search text.
2. Create from Library → it appears under BROWSE EXERCISES in its muscle group
   with a Custom marker.
3. Add a variation to a **curated** exercise → it appears in that exercise's
   variation menu in the picker.
4. Notes saved on a curated exercise persist and re-read on the detail screen.
5. Archive a custom exercise that a workout already uses → it vanishes from the
   picker while the workout still renders it and its logged history is unchanged.

Nothing in the editor touches WCSession, widgets or Live Activities, so no
`useMock()` gating is required — but per `project.yml` conventions,
`xcodegen generate` must be run after adding the new `.swift` files.
