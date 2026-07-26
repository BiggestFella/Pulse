# Custom Exercises & Variations Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a user create, edit and archive their own exercises, attach their own variations to any exercise (curated or custom), and keep private notes on any exercise.

**Architecture:** `exercises` and `variations` gain a nullable `user_id` (`null` = curated global catalog, non-null = that user's row) plus `archived_at`; notes live in a new per-user `exercise_notes` table read via an embedded select. Custom rows are therefore *just more rows* — every existing catalog query, the builders' picker, the swap sheet, Library browse, PRs and stats pick them up with no query changes. One new `ExerciseEditor` feature (View + `@Observable` model) is reached from four entry points.

**Tech Stack:** SwiftUI (iOS 17+), Swift Concurrency, `@Observable` MVVM, Supabase (PostgREST + RLS), XCTest, XcodeGen.

**Spec:** [`docs/superpowers/specs/2026-07-26-custom-exercises-and-variations-design.md`](../specs/2026-07-26-custom-exercises-and-variations-design.md)

---

## Before you start

Read these first — they carry decisions this plan depends on:

- `CLAUDE.md` — design-system rules (never hardcode colors/spacing), XcodeGen rule, git/PR conventions.
- `supabase/migrations/0016_rls_reference_ownership.sql` — the reference-ownership `WITH CHECK` pattern every new policy copies.
- `supabase/migrations/0019_value_constraints_and_catalog_integrity.sql` — the composite FK `exercises.(default_variation_id, id) → variations(id, exercise_id)`. This is why creating an exercise with a default variation is a three-statement sequence, not one insert.
- `Pulse/Features/ActiveWorkout/ActiveSessionSnapshot.swift` — persisted to disk and versioned. Task 2 explains why we make decoding tolerant instead of bumping the version.

**XCTest and `await` do not mix inside assertions.** `XCTAssertTrue`/`XCTAssertEqual`/`XCTAssertNil` take non-`async` `@autoclosure` parameters, so `XCTAssertTrue(try await repo.fetchCatalog().contains { ... })` fails to compile with *"'async' call in an autoclosure that does not support concurrency"*. Hoist every `await` into a `let` first, then assert on the binding. Some test code in this plan still has the inline shape — fix it as you go rather than fighting the compiler.

**Two facts that will bite you if you miss them:**

1. **`Exercise` and `Variation` are `Codable` and persisted to disk**, inside `ActiveSessionSnapshot` (resume-after-kill, read back by `FileActiveSessionStore`). Adding a non-optional stored property to a `Codable` struct makes the *synthesized* decoder throw on any older payload that lacks the key — which would silently kill in-progress-workout resume across an app update. Task 2 adds explicit tolerant decoders.

   They do **not** cross WCSession, despite what an earlier draft of this plan said: `project.yml`'s `PulseWatch` target does not compile `WorkoutModels.swift`, the outbound channel encodes only `WorkoutSyncSnapshot` (which carries `exerciseName: String`), and the inbound one decodes a payload-free `WorkoutCommand` enum. Disk persistence is the only reason tolerant decoding is needed.
2. **Run `xcodegen generate` after adding any new `.swift` file** (app or test target). The build can deceptively pass until the first reference to the new file.

### File structure

**Created:**

| File | Responsibility |
|---|---|
| `supabase/migrations/0022_custom_exercises.sql` | `user_id` + `archived_at` columns, `exercise_notes` table, all new RLS policies |
| `Pulse/Features/ExerciseEditor/ExerciseEditorModel.swift` | `@Observable` editor state: fields, validation, duplicate detection, save sequencing |
| `Pulse/Features/ExerciseEditor/ExerciseEditorView.swift` | The editor sheet UI (Theme tokens only) |
| `Pulse/Features/ExerciseEditor/ExerciseEditorIntent.swift` | The `.create` / `.edit` / `.addVariation` intent enum + its prefill rules |
| `PulseTests/Features/ExerciseEditor/ExerciseEditorModelTests.swift` | Editor model unit tests |
| `PulseTests/Data/InMemoryExerciseRepositoryTests.swift` | Repository behaviour: archive filtering, variation writes, notes |
| `PulseUITests/CustomExerciseFlowUITests.swift` | The five acceptance criteria |

**Modified:**

| File | Change |
|---|---|
| `scripts/ci-rls-smoke.sql` | Cross-user cases for the three new policy sets |
| `Pulse/Core/Models/WorkoutModels.swift:19-31` | New fields on `Variation`/`Exercise` + tolerant decoders |
| `Pulse/Core/Data/Repositories/ExerciseRepository.swift` | Four new protocol methods |
| `Pulse/Core/Data/Supabase/Rows/Rows.swift:7-40` | Decode `user_id`/`archived_at`, embed `exercise_notes`, write-row DTOs |
| `Pulse/Core/Data/Supabase/SupabaseExerciseRepository.swift` | Implement the writes; archived filtering; ordered variation embed |
| `Pulse/Core/Data/Mock/InMemoryExerciseRepository.swift` | Mirror all of it against `MockStore` |
| `Pulse/Core/Data/Mock/SampleData.swift:29-54` | One custom exercise with a variation and notes |
| `Pulse/Features/Builders/ExercisePickerLogic.swift` | Archived-variation filtering (unit-testable) |
| `Pulse/Features/Builders/ExercisePickerSheet.swift` | Optional "create" row, Custom marker |
| `Pulse/Features/Builders/WorkoutBuilderView.swift` | Host the editor; reload catalog; auto-select the new exercise |
| `Pulse/Features/Library/LibraryRoute.swift` | `.exerciseCreate` case |
| `Pulse/Features/Library/CreateChooserSheet.swift` | 4th "Exercise" option |
| `Pulse/Features/Library/LibraryView.swift` | Route the new case; Custom marker in browse rows |
| `Pulse/Features/ExerciseDetail/ExerciseDetailModel.swift` | Notes + add-variation + archive actions |
| `Pulse/Features/ExerciseDetail/ExerciseDetailView.swift` | Surface those actions |
| `Pulse/Features/ActiveWorkout/Sheets/SwapSheet.swift` | Pass the create callback through |

**`project.yml` needs no edit.** Its targets glob whole directories (`- path: Pulse`, `sources: [PulseTests]`, `sources: [PulseUITests]`), so a new folder is picked up automatically — but you still must run `xcodegen generate` for the new files to enter the project.

### Local environment constraint: no Docker

**`supabase start` / `supabase db reset` / `scripts/ci-rls-smoke.sh` cannot run on this machine** — the `supabase` CLI is installed but Docker is not. Do not try to install Docker and do not treat this as a task blocker.

What this means per task:

- **Task 1**: run `scripts/check-migration-versions.sh` and `scripts/check-design-tokens.sh` locally (both work — no Docker). Write the migration and the smoke-test cases, then **stop there**; the SQL itself is verified by CI.
- **Task 11**: the `migrations` required check is verified by CI, not locally. Record in `verification.md` that it was deferred to CI and why — do not claim a local pass you did not observe.
- CI's `migration-checks` job runs on `ubuntu-latest` (`.github/workflows/ci.yml:23`) and does run `supabase start`, `supabase db reset` and `scripts/ci-rls-smoke.sh`. The RLS policies and the new smoke cases are therefore genuinely enforced — on the PR, not on this laptop.

Everything else (build, unit tests, UI tests) runs locally and must pass locally.

### Commands you will use

Run these from the repo root. Simulator selection matches CI.

```bash
xcodegen generate
```

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

Single unit test class while working:

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests/ExerciseEditorModelTests
```

---

## Task 1: Migration + RLS smoke coverage

**Files:**
- Create: `supabase/migrations/0022_custom_exercises.sql`
- Modify: `scripts/ci-rls-smoke.sql` (append before the final `rollback;`)

`0021` is taken by `0021_leg_curl_seated_lying.sql`. Everything here is additive and idempotent so it can be pasted into the Supabase dashboard SQL editor — migrations do **not** auto-apply to the live project.

- [x] **Step 1: Write the migration**

Create `supabase/migrations/0022_custom_exercises.sql`:

```sql
-- Custom exercises & variations. The catalog stops being read-only: a nullable
-- user_id splits each table into curated rows (user_id is null, seeded in
-- 0005/0006/0011/0012/0021) and user-owned rows. Curated rows stay unwritable
-- from the app because every write policy requires user_id = auth.uid().
--
-- Deleting is archiving: workout_exercises.exercise_id and
-- session_sets.exercise_id are `references exercises(id)` with no ON DELETE
-- action (RESTRICT), so a logged exercise could not be hard-deleted anyway, and
-- archiving keeps history, PRs and stats correct.
--
-- Additive + idempotent. Existing rows get user_id = null / archived_at = null
-- and behave exactly as before, so this is safe to apply to the live project.

-- ── 1. Ownership + archive columns ──────────────────────────────────────────
alter table exercises
  add column if not exists user_id uuid references auth.users(id) on delete cascade,
  add column if not exists archived_at timestamptz;

alter table variations
  add column if not exists user_id uuid references auth.users(id) on delete cascade,
  add column if not exists archived_at timestamptz;

comment on column exercises.user_id is
  'Owner of a custom exercise; NULL = curated global catalog row. Maps to Exercise.isCustom.';
comment on column exercises.archived_at is
  'Set when the user archives a custom exercise. Archived rows are hidden from pick lists but still referenced by existing workouts and logged sets.';

-- Indexes for the select-policy predicate and the archived filter.
-- Naming follows 0017: idx_<table>_<column>, used by all 12 indexes there.
create index if not exists idx_exercises_user_id on exercises (user_id);
create index if not exists idx_variations_user_id on variations (user_id);

-- ── 2. Per-user notes on ANY exercise (curated included) ────────────────────
-- Notes cannot live on `exercises` because a user may not write a curated row.
create table if not exists exercise_notes (
  user_id uuid not null references auth.users(id) on delete cascade,
  exercise_id uuid not null references exercises(id) on delete cascade,
  text text not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, exercise_id)
);

alter table exercise_notes enable row level security;

-- ── 3. exercises RLS ────────────────────────────────────────────────────────
-- Select widens from "every authenticated user sees every row" (0018) to
-- "curated rows plus my own". Writes are new and owner-only. `(select auth.uid())`
-- so Postgres evaluates it once per statement (0017).
drop policy if exists "read_exercises" on exercises;
create policy "read_exercises" on exercises
  for select
  to authenticated
  using (user_id is null or user_id = (select auth.uid()));

drop policy if exists "insert_own_exercises" on exercises;
create policy "insert_own_exercises" on exercises
  for insert
  to authenticated
  with check (user_id = (select auth.uid()));

-- USING and WITH CHECK both required: a row can neither be updated out of
-- ownership nor a curated row updated into it.
drop policy if exists "update_own_exercises" on exercises;
create policy "update_own_exercises" on exercises
  for update
  to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "delete_own_exercises" on exercises;
create policy "delete_own_exercises" on exercises
  for delete
  to authenticated
  using (user_id = (select auth.uid()));

-- ── 4. variations RLS ───────────────────────────────────────────────────────
-- Writes additionally require exercise_id to point at an exercise the caller
-- can see — curated or their own (the 0016 reference-ownership pattern). This
-- is what allows attaching a custom variation to a curated exercise.
drop policy if exists "read_variations" on variations;
create policy "read_variations" on variations
  for select
  to authenticated
  using (user_id is null or user_id = (select auth.uid()));

drop policy if exists "insert_own_variations" on variations;
create policy "insert_own_variations" on variations
  for insert
  to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from exercises e
                where e.id = exercise_id
                  and (e.user_id is null or e.user_id = (select auth.uid())))
  );

drop policy if exists "update_own_variations" on variations;
create policy "update_own_variations" on variations
  for update
  to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from exercises e
                where e.id = exercise_id
                  and (e.user_id is null or e.user_id = (select auth.uid())))
  );

drop policy if exists "delete_own_variations" on variations;
create policy "delete_own_variations" on variations
  for delete
  to authenticated
  using (user_id = (select auth.uid()));

-- ── 5. exercise_notes RLS ───────────────────────────────────────────────────
drop policy if exists "own_exercise_notes" on exercise_notes;
create policy "own_exercise_notes" on exercise_notes
  for all
  to authenticated
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and exists (select 1 from exercises e
                where e.id = exercise_id
                  and (e.user_id is null or e.user_id = (select auth.uid())))
  );
```

- [x] **Step 2: Verify the version check passes**

```bash
scripts/check-migration-versions.sh
```

Expected: PASS (sequential numbering, no gap or duplicate). **Do not run `supabase start` / `supabase db reset`** — no Docker on this machine (see "Local environment constraint" above). CI replays all 22 migrations from scratch.

- [x] **Step 3: Write the failing RLS smoke cases**

The fixtures for users A and B already exist near the top of `scripts/ci-rls-smoke.sql`. Append this block immediately **before** the closing `rollback;`:

```sql
-- ── Custom exercises & variations (0022) ─────────────────────────────────────
-- Fixtures must be inserted as postgres (RLS-free), so drop back to superuser.
reset role;

insert into exercises (id, user_id, name, muscle_group) values
  ('aaaaaaaa-0000-0000-0000-0000000000e0', 'aaaaaaaa-0000-0000-0000-000000000001', 'A custom lift', 'Chest'),
  ('bbbbbbbb-0000-0000-0000-0000000000e0', 'bbbbbbbb-0000-0000-0000-000000000001', 'B custom lift', 'Chest');

insert into variations (id, exercise_id, user_id, name) values
  ('aaaaaaaa-0000-0000-0000-0000000000e1', 'aaaaaaaa-0000-0000-0000-0000000000e0',
   'aaaaaaaa-0000-0000-0000-000000000001', 'A custom variation'),
  ('bbbbbbbb-0000-0000-0000-0000000000e1', 'bbbbbbbb-0000-0000-0000-0000000000e0',
   'bbbbbbbb-0000-0000-0000-000000000001', 'B custom variation');

insert into exercise_notes (user_id, exercise_id, text) values
  ('bbbbbbbb-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-0000000000e0', 'B private note');

-- Become user A again.
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

do $$
begin
  -- A sees curated rows + their own, never B's.
  if exists (select 1 from exercises where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s custom exercises';
  end if;
  if not exists (select 1 from exercises where id = 'aaaaaaaa-0000-0000-0000-0000000000e0') then
    raise exception 'RLS regression: user A cannot read their own custom exercise';
  end if;
  if not exists (select 1 from exercises where user_id is null) then
    raise exception 'RLS regression: curated catalog is no longer readable';
  end if;
  if exists (select 1 from variations where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s custom variations';
  end if;
  if exists (select 1 from exercise_notes where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s exercise notes';
  end if;
end $$;

do $$
declare curated_id uuid;
begin
  select id into curated_id from exercises where user_id is null limit 1;

  -- A must not create an exercise owned by B.
  begin
    insert into exercises (user_id, name, muscle_group)
      values ('bbbbbbbb-0000-0000-0000-000000000001', 'smuggled', 'Chest');
    raise exception 'RLS hole: user A inserted an exercise owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;

  -- A must not create a curated (unowned) exercise.
  begin
    insert into exercises (user_id, name, muscle_group) values (null, 'fake curated', 'Chest');
    raise exception 'RLS hole: user A inserted a curated exercise';
  exception when insufficient_privilege then null; -- expected
  end;

  -- A must not edit or archive a curated exercise.
  begin
    update exercises set name = 'defaced' where id = curated_id;
    if found then
      raise exception 'RLS hole: user A updated a curated exercise';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A must not edit B's custom exercise.
  begin
    update exercises set archived_at = now() where id = 'bbbbbbbb-0000-0000-0000-0000000000e0';
    if found then
      raise exception 'RLS hole: user A archived user B''s custom exercise';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A MAY attach their own variation to a curated exercise: the whole point.
  insert into variations (exercise_id, user_id, name)
    values (curated_id, 'aaaaaaaa-0000-0000-0000-000000000001', 'A on curated');

  -- A must not attach a variation owned by B, even to their own exercise.
  begin
    insert into variations (exercise_id, user_id, name)
      values ('aaaaaaaa-0000-0000-0000-0000000000e0',
              'bbbbbbbb-0000-0000-0000-000000000001', 'smuggled');
    raise exception 'RLS hole: user A inserted a variation owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;

  -- A must not attach a variation to B's exercise (invisible parent).
  begin
    insert into variations (exercise_id, user_id, name)
      values ('bbbbbbbb-0000-0000-0000-0000000000e0',
              'aaaaaaaa-0000-0000-0000-000000000001', 'smuggled');
    raise exception 'RLS hole: user A attached a variation to user B''s exercise';
  exception when insufficient_privilege then null; -- expected
  end;

  -- A MAY note a curated exercise; A must not write a note as B.
  insert into exercise_notes (user_id, exercise_id, text)
    values ('aaaaaaaa-0000-0000-0000-000000000001', curated_id, 'A private note');
  begin
    insert into exercise_notes (user_id, exercise_id, text)
      values ('bbbbbbbb-0000-0000-0000-000000000001', curated_id, 'smuggled');
    raise exception 'RLS hole: user A wrote an exercise note owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;
end $$;
```

> Note the `if found then raise` shape on the two UPDATE cases: RLS filters an
> UPDATE's `USING` clause silently (0 rows affected, no error) rather than
> raising `insufficient_privilege`. Asserting only on the exception would let a
> real hole pass. The `exception` handler stays because a `WITH CHECK` violation
> *does* raise.

- [x] **Step 4: Verify the SQL by inspection, not execution**

No Docker, so the smoke test cannot be executed here — and per the repo memory on stash risk, **do not stash-juggle** to simulate a pre-migration run.

Instead, re-read your two files against this checklist and confirm each line:

1. Every new policy names `(select auth.uid())`, never bare `auth.uid()` (0017's per-statement evaluation).
2. Every write policy on `exercises` requires `user_id = (select auth.uid())` — so a curated row (`user_id is null`) can never be written.
3. `insert_own_variations` / `update_own_variations` also require the parent `exercise_id` to be visible to the caller.
4. The smoke test's two UPDATE cases assert `if found then raise` — RLS filters an UPDATE's `USING` clause **silently** (0 rows, no error), so asserting only on `insufficient_privilege` would let a real hole pass.
5. `reset role;` appears before the new fixtures are inserted, and `set local role authenticated;` + `set_config('request.jwt.claims', ...)` before the assertions.
6. Every statement is idempotent (`add column if not exists`, `create table if not exists`, `drop policy if exists` before each `create policy`).

- [x] **Step 5: Run the two checks that do work locally**

```bash
scripts/check-migration-versions.sh && scripts/check-design-tokens.sh
```

Expected: both PASS. The `supabase db reset` + `ci-rls-smoke.sh` half of the `migrations` check runs on CI's ubuntu job — flag in your report that it is unverified locally.

- [x] **Step 6: Commit**

```bash
git add supabase/migrations/0022_custom_exercises.sql scripts/ci-rls-smoke.sql
git commit -m "feat(db): user-owned exercises, variations and notes with RLS"
```

---

## Task 2: Domain model fields with tolerant decoding

**Files:**
- Modify: `Pulse/Core/Models/WorkoutModels.swift:19-31`
- Test: `PulseTests/WorkoutModelsTests.swift`

`Exercise` and `Variation` are `Codable` and get persisted to disk inside `ActiveSessionSnapshot`. The synthesized decoder throws when a key is absent, so new non-optional properties would break resume-after-kill for anyone who updates mid-workout. Explicit `decodeIfPresent` decoders avoid that **and** avoid bumping `ActiveSessionSnapshot.currentVersion` (which would discard those snapshots outright).

Apply `decodeIfPresent` **only to the genuinely new keys** (`isCustom`, `archivedAt`, `notes`). Leave `variations` as a required `decode`: Swift's synthesized `Decodable` never falls back to a property's default for a non-Optional property, so every historical payload already carries the key — and widening it would defeat `FileActiveSessionStore.load()`, which deliberately discards a snapshot on any decode throw. A truncated file should fail loudly, not decode into an exercise with silently empty variations.

- [x] **Step 1: Write the failing tests**

Append to `PulseTests/WorkoutModelsTests.swift`:

```swift
// MARK: - Custom exercise fields (tolerant decoding)

func testExerciseDecodesLegacyPayloadWithoutCustomFields() throws {
    // A snapshot written by a build that predates custom exercises.
    let json = """
    {"id":"11111111-1111-1111-1111-111111111111","name":"Bench Press",
     "muscleGroup":"Chest","variations":[]}
    """.data(using: .utf8)!
    let ex = try JSONDecoder().decode(Exercise.self, from: json)
    XCTAssertEqual(ex.name, "Bench Press")
    XCTAssertFalse(ex.isCustom)
    XCTAssertNil(ex.archivedAt)
    XCTAssertNil(ex.notes)
}

func testVariationDecodesLegacyPayloadWithoutCustomFields() throws {
    let json = """
    {"id":"22222222-2222-2222-2222-222222222222","name":"Barbell"}
    """.data(using: .utf8)!
    let v = try JSONDecoder().decode(Variation.self, from: json)
    XCTAssertEqual(v.name, "Barbell")
    XCTAssertFalse(v.isCustom)
    XCTAssertNil(v.archivedAt)
}

func testExerciseRoundTripsCustomFields() throws {
    let archived = Date(timeIntervalSince1970: 1_700_000_000)
    let original = Exercise(name: "Hammer Row", muscleGroup: "Back",
                            variations: [Variation(name: "Neutral", equipment: "Machine",
                                                   isCustom: true)],
                            defaultVariationID: nil,
                            isCustom: true, archivedAt: archived, notes: "seat pin 4")
    let decoded = try JSONDecoder().decode(
        Exercise.self, from: try JSONEncoder().encode(original))
    XCTAssertEqual(decoded, original)
    XCTAssertTrue(decoded.isCustom)
    XCTAssertEqual(decoded.notes, "seat pin 4")
    XCTAssertEqual(decoded.archivedAt, archived)
    XCTAssertTrue(decoded.variations[0].isCustom)
}
```

- [x] **Step 2: Run to verify it fails**

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests/WorkoutModelsTests
```

Expected: compile failure — `Exercise` has no member `isCustom`.

- [x] **Step 3: Add the fields and decoders**

Replace `Pulse/Core/Models/WorkoutModels.swift:19-31` with:

```swift
struct Variation: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var equipment: String?
    /// True when this variation is one the user created (a non-null `user_id`
    /// server-side). The owning user id itself never reaches the domain layer.
    var isCustom: Bool = false
    /// Set when the user archives it: hidden from pick lists, still rendered
    /// wherever a workout or logged set already references it.
    var archivedAt: Date? = nil

    private enum CodingKeys: String, CodingKey { case id, name, equipment, isCustom, archivedAt }

    init(id: UUID = UUID(), name: String, equipment: String? = nil,
         isCustom: Bool = false, archivedAt: Date? = nil) {
        self.id = id; self.name = name; self.equipment = equipment
        self.isCustom = isCustom; self.archivedAt = archivedAt
    }

    /// Hand-written so an `ActiveSessionSnapshot` persisted to disk by a build
    /// that predates custom variations still decodes through
    /// `FileActiveSessionStore` instead of throwing on the missing keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        equipment = try c.decodeIfPresent(String.self, forKey: .equipment)
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
    }
}

struct Exercise: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var muscleGroup: String
    var variations: [Variation]
    var defaultVariationID: Variation.ID?
    /// True when the user created this exercise. Curated catalog rows are false.
    var isCustom: Bool = false
    var archivedAt: Date? = nil
    /// The signed-in user's private note for this exercise — available on curated
    /// exercises too (it is stored per-user in `exercise_notes`, not on the row).
    var notes: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, name, muscleGroup, variations, defaultVariationID, isCustom, archivedAt, notes
    }

    init(id: UUID = UUID(), name: String, muscleGroup: String,
         variations: [Variation], defaultVariationID: Variation.ID? = nil,
         isCustom: Bool = false, archivedAt: Date? = nil, notes: String? = nil) {
        self.id = id; self.name = name; self.muscleGroup = muscleGroup
        self.variations = variations; self.defaultVariationID = defaultVariationID
        self.isCustom = isCustom; self.archivedAt = archivedAt; self.notes = notes
    }

    /// See `Variation.init(from:)` — tolerant of payloads written before these
    /// three keys existed, so an in-progress workout survives an app update.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        muscleGroup = try c.decode(String.self, forKey: .muscleGroup)
        // Required, not decodeIfPresent: every historical payload carries it
        // (a non-Optional property never falls back to its default on decode),
        // and a snapshot missing it should be discarded, not silently emptied.
        variations = try c.decode([Variation].self, forKey: .variations)
        defaultVariationID = try c.decodeIfPresent(UUID.self, forKey: .defaultVariationID)
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }
}
```

Explicit memberwise inits are required here: writing any `init(from:)` suppresses the synthesized memberwise init, and existing call sites (`SampleData.ex`, `ExerciseRow.toModel`, tests) depend on it.

- [x] **Step 4: Run tests to verify they pass**

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests/WorkoutModelsTests
```

Expected: PASS, including the three new tests.

- [x] **Step 5: Build the whole app to catch call sites**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

Expected: BUILD SUCCEEDED. The default arguments mean no existing call site needs changing; if one errors, add the argument rather than removing a default.

- [x] **Step 6: Commit**

```bash
git add Pulse/Core/Models/WorkoutModels.swift PulseTests/WorkoutModelsTests.swift
git commit -m "feat(models): isCustom, archivedAt and notes on Exercise and Variation"
```

---

## Task 3: Repository protocol + in-memory implementation

**Files:**
- Modify: `Pulse/Core/Data/Repositories/ExerciseRepository.swift`
- Modify: `Pulse/Core/Data/Mock/InMemoryExerciseRepository.swift`
- Create: `PulseTests/Data/InMemoryExerciseRepositoryTests.swift`

Only two types conform to `ExerciseRepository` (`InMemoryExerciseRepository`, `SupabaseExerciseRepository`), so growing the protocol is cheap. This task does the protocol + mock; Task 4 does Supabase.

- [x] **Step 1: Write the failing tests**

Create `PulseTests/Data/InMemoryExerciseRepositoryTests.swift`:

```swift
import XCTest
@testable import Pulse

@MainActor
final class InMemoryExerciseRepositoryTests: XCTestCase {
    private var store: MockStore!
    private var repo: InMemoryExerciseRepository!

    override func setUp() async throws {
        store = MockStore()
        repo = InMemoryExerciseRepository(store: store)
    }

    private func makeCustom(_ name: String, muscle: String = "Chest") async throws -> Exercise {
        try await repo.saveExercise(
            Exercise(name: name, muscleGroup: muscle, variations: [], isCustom: true))
    }

    func testSaveExerciseInsertsThenUpdates() async throws {
        let created = try await makeCustom("Hammer Row", muscle: "Back")
        XCTAssertTrue(try await repo.fetchCatalog().contains { $0.id == created.id })

        var renamed = created
        renamed.name = "Hammer Row (Wide)"
        _ = try await repo.saveExercise(renamed)
        let fetched = try await repo.fetchExercise(id: created.id)
        XCTAssertEqual(fetched?.name, "Hammer Row (Wide)")
        XCTAssertEqual(try await repo.fetchCatalog().filter { $0.id == created.id }.count, 1)
    }

    func testArchivedExerciseLeavesPickListsButStaysFetchableByID() async throws {
        let created = try await makeCustom("Belt Squat", muscle: "Legs")
        try await repo.archiveExercise(id: created.id)

        XCTAssertFalse(try await repo.fetchCatalog().contains { $0.id == created.id })
        XCTAssertFalse(try await repo.fetchExercises(muscleGroup: "Legs").contains { $0.id == created.id })
        let anyLegs = try await repo.fetchCatalog().first { $0.muscleGroup == "Legs" }!
        XCTAssertFalse(try await repo.alternatives(for: anyLegs.id).contains { $0.id == created.id })

        // Still resolvable so history and existing workouts render.
        let fetched = try await repo.fetchExercise(id: created.id)
        XCTAssertEqual(fetched?.id, created.id)
        XCTAssertNotNil(fetched?.archivedAt)
    }

    func testSaveVariationAttachesToACuratedExercise() async throws {
        let curated = try await repo.fetchCatalog().first { !$0.isCustom }!
        let before = curated.variations.count
        let v = try await repo.saveVariation(
            Variation(name: "Smith", equipment: "Smith machine", isCustom: true),
            exerciseID: curated.id)

        let after = try await repo.fetchExercise(id: curated.id)!
        XCTAssertEqual(after.variations.count, before + 1)
        XCTAssertTrue(after.variations.contains { $0.id == v.id && $0.isCustom })
        // The curated exercise itself is untouched.
        XCTAssertFalse(after.isCustom)
        XCTAssertEqual(after.defaultVariationID, curated.defaultVariationID)
    }

    func testArchivedVariationStaysInTheEmbedForHistory() async throws {
        let curated = try await repo.fetchCatalog().first { !$0.isCustom }!
        let v = try await repo.saveVariation(
            Variation(name: "Temporary", isCustom: true), exerciseID: curated.id)
        try await repo.archiveVariation(id: v.id)

        let after = try await repo.fetchExercise(id: curated.id)!
        let stored = after.variations.first { $0.id == v.id }
        XCTAssertNotNil(stored, "archived variations must survive so logged sets render their name")
        XCTAssertNotNil(stored?.archivedAt)
    }

    func testSaveNotesUpsertsAndTrimmedEmptyClears() async throws {
        let curated = try await repo.fetchCatalog().first { !$0.isCustom }!
        try await repo.saveNotes("seat pin 4", for: curated.id)
        XCTAssertEqual(try await repo.fetchExercise(id: curated.id)?.notes, "seat pin 4")

        try await repo.saveNotes("pronated grip", for: curated.id)
        XCTAssertEqual(try await repo.fetchExercise(id: curated.id)?.notes, "pronated grip")

        try await repo.saveNotes("   ", for: curated.id)
        XCTAssertNil(try await repo.fetchExercise(id: curated.id)?.notes)
    }

    func testForcedErrorModeAppliesToWrites() async throws {
        store.forceError = true
        do {
            _ = try await repo.saveExercise(
                Exercise(name: "X", muscleGroup: "Chest", variations: [], isCustom: true))
            XCTFail("expected RepositoryError.forced")
        } catch {
            XCTAssertEqual(error as? RepositoryError, .forced)
        }
    }
}
```

- [x] **Step 2: Run to verify it fails**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

Expected: compile failure — no `archiveExercise`, `saveVariation`, `archiveVariation` or `saveNotes` member.

- [x] **Step 3: Extend the protocol**

Replace `Pulse/Core/Data/Repositories/ExerciseRepository.swift` with:

```swift
import Foundation

/// The exercise catalog and its variations. Curated rows (`isCustom == false`)
/// are read-only; the write methods only ever succeed against the signed-in
/// user's own rows, except `saveVariation` and `saveNotes`, which may also
/// attach to a curated exercise.
protocol ExerciseRepository {
    /// Pick lists: excludes archived exercises.
    func fetchCatalog() async throws -> [Exercise]
    func fetchExercises(muscleGroup: String) async throws -> [Exercise]
    /// Deliberately returns archived exercises too, so history and workouts that
    /// already reference one still resolve it.
    func fetchExercise(id: Exercise.ID) async throws -> Exercise?
    /// Same-muscle-group alternatives for the swap sheet (excludes `exerciseID`
    /// and archived exercises).
    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise]

    /// Insert or update ONE owned exercise row (name, muscle group, default
    /// variation). Does not diff nested variations — use `saveVariation`.
    func saveExercise(_ exercise: Exercise) async throws -> Exercise
    func archiveExercise(id: Exercise.ID) async throws
    /// Valid against a curated exercise: that is how a user adds their own
    /// variation to a catalog movement.
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation
    func archiveVariation(id: Variation.ID) async throws
    /// Upserts the caller's private note. Whitespace-only text clears it.
    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws
}
```

- [x] **Step 4: Implement in the in-memory repository**

Replace `Pulse/Core/Data/Mock/InMemoryExerciseRepository.swift` with:

```swift
import Foundation

@MainActor
struct InMemoryExerciseRepository: ExerciseRepository {
    let store: MockStore

    // MARK: Reads

    func fetchCatalog() async throws -> [Exercise] {
        try await store.gate()
        return store.exercises.filter { $0.archivedAt == nil }
    }
    func fetchExercises(muscleGroup: String) async throws -> [Exercise] {
        try await store.gate()
        return store.exercises.filter { $0.muscleGroup == muscleGroup && $0.archivedAt == nil }
    }
    /// Archived rows included on purpose (history / existing workouts).
    func fetchExercise(id: Exercise.ID) async throws -> Exercise? {
        try await store.gate(); return store.exercises.first { $0.id == id }
    }
    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        try await store.gate()
        guard let base = store.exercises.first(where: { $0.id == exerciseID }) else { return [] }
        return store.exercises.filter {
            $0.muscleGroup == base.muscleGroup && $0.id != exerciseID && $0.archivedAt == nil
        }
    }

    // MARK: Writes

    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        try await store.gate()
        if let i = store.exercises.firstIndex(where: { $0.id == exercise.id }) {
            // Preserve variations: saveExercise never diffs them.
            var updated = exercise
            updated.variations = store.exercises[i].variations
            store.exercises[i] = updated
            return updated
        }
        store.exercises.append(exercise)
        return exercise
    }

    func archiveExercise(id: Exercise.ID) async throws {
        try await store.gate()
        guard let i = store.exercises.firstIndex(where: { $0.id == id }) else {
            throw RepositoryError.notFound
        }
        store.exercises[i].archivedAt = Date()
    }

    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        try await store.gate()
        guard let i = store.exercises.firstIndex(where: { $0.id == exerciseID }) else {
            throw RepositoryError.notFound
        }
        if let j = store.exercises[i].variations.firstIndex(where: { $0.id == variation.id }) {
            store.exercises[i].variations[j] = variation
        } else {
            store.exercises[i].variations.append(variation)
        }
        return variation
    }

    func archiveVariation(id: Variation.ID) async throws {
        try await store.gate()
        for i in store.exercises.indices {
            if let j = store.exercises[i].variations.firstIndex(where: { $0.id == id }) {
                store.exercises[i].variations[j].archivedAt = Date()
                return
            }
        }
        throw RepositoryError.notFound
    }

    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        try await store.gate()
        guard let i = store.exercises.firstIndex(where: { $0.id == exerciseID }) else {
            throw RepositoryError.notFound
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        store.exercises[i].notes = trimmed.isEmpty ? nil : trimmed
    }
}
```

- [x] **Step 5: Stub the Supabase conformance so the app still builds**

Task 4 fills these in. For now add to `SupabaseExerciseRepository` so the protocol is satisfied:

```swift
    func archiveExercise(id: Exercise.ID) async throws { throw RepositoryError.notImplemented }
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        throw RepositoryError.notImplemented
    }
    func archiveVariation(id: Variation.ID) async throws { throw RepositoryError.notImplemented }
    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        throw RepositoryError.notImplemented
    }
```

- [x] **Step 6: Run tests to verify they pass**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests/InMemoryExerciseRepositoryTests
```

Expected: PASS, 6 tests.

- [x] **Step 7: Commit**

```bash
git add Pulse/Core/Data/Repositories/ExerciseRepository.swift Pulse/Core/Data/Mock/InMemoryExerciseRepository.swift Pulse/Core/Data/Supabase/SupabaseExerciseRepository.swift PulseTests/Data/InMemoryExerciseRepositoryTests.swift
git commit -m "feat(data): exercise write methods on the repository protocol and mock"
```

---

## Task 4: Supabase repository implementation

**Files:**
- Modify: `Pulse/Core/Data/Supabase/Rows/Rows.swift:7-40`
- Modify: `Pulse/Core/Data/Supabase/SupabaseExerciseRepository.swift`
- Test: `PulseTests/Data/ExerciseRowDecodingTests.swift` (create)

The live repository has no unit-testable seam (no local PostgREST in the unit suite), so the tests here cover the **row decoding** — which is where the bugs actually live — and the RLS behaviour is covered by Task 1's smoke test.

- [x] **Step 1: Write the failing decoding tests**

Create `PulseTests/Data/ExerciseRowDecodingTests.swift`:

```swift
import XCTest
@testable import Pulse

final class ExerciseRowDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> Exercise {
        try SupabaseDecoding.decoder
            .decode(ExerciseRow.self, from: json.data(using: .utf8)!)
            .toModel()
    }

    func testCuratedRowIsNotCustomAndHasNoNotes() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Bench Press",
         "muscle_group":"Chest","default_variation_id":null,"user_id":null,
         "archived_at":null,"variations":[],"exercise_notes":[]}
        """)
        XCTAssertFalse(ex.isCustom)
        XCTAssertNil(ex.notes)
        XCTAssertNil(ex.archivedAt)
    }

    func testOwnedRowIsCustomAndCarriesArchivedAt() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Belt Squat",
         "muscle_group":"Legs","default_variation_id":null,
         "user_id":"99999999-9999-9999-9999-999999999999",
         "archived_at":"2026-07-26T10:00:00Z","variations":[],"exercise_notes":[]}
        """)
        XCTAssertTrue(ex.isCustom)
        XCTAssertNotNil(ex.archivedAt)
    }

    func testEmbeddedNoteBecomesExerciseNotes() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Bench Press",
         "muscle_group":"Chest","default_variation_id":null,"user_id":null,
         "archived_at":null,"variations":[],
         "exercise_notes":[{"text":"seat pin 4"}]}
        """)
        XCTAssertEqual(ex.notes, "seat pin 4")
    }

    func testVariationOwnershipAndArchiveDecode() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Shoulder Press",
         "muscle_group":"Shoulders","default_variation_id":null,"user_id":null,
         "archived_at":null,"exercise_notes":[],
         "variations":[
           {"id":"22222222-2222-2222-2222-222222222222","name":"Barbell",
            "equipment":null,"user_id":null,"archived_at":null},
           {"id":"33333333-3333-3333-3333-333333333333","name":"Smith",
            "equipment":"Smith machine",
            "user_id":"99999999-9999-9999-9999-999999999999",
            "archived_at":"2026-07-26T10:00:00Z"}]}
        """)
        XCTAssertFalse(ex.variations[0].isCustom)
        XCTAssertTrue(ex.variations[1].isCustom)
        XCTAssertEqual(ex.variations[1].equipment, "Smith machine")
        XCTAssertNotNil(ex.variations[1].archivedAt)
    }
}
```

- [x] **Step 2: Run to verify it fails**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

Expected: compile failure — `ExerciseRow` has no `userId` / `exerciseNotes` member.

- [x] **Step 3: Extend the row DTOs**

Replace `Pulse/Core/Data/Supabase/Rows/Rows.swift:7-12` (`VariationRow`) and `:26-40` (`ExerciseRow`) with:

```swift
struct VariationRow: Codable {
    let id: UUID
    let name: String
    let equipment: String?
    let userId: UUID?          // user_id — nil = curated
    let archivedAt: Date?      // archived_at

    func toModel() -> Variation {
        Variation(id: id, name: name, equipment: equipment,
                  isCustom: userId != nil, archivedAt: archivedAt)
    }
}

/// The caller's private note, embedded from `exercise_notes`. RLS limits the
/// embed to the signed-in user's row, so the array is 0 or 1 element.
struct ExerciseNoteRow: Codable {
    let text: String
}

struct ExerciseRow: Codable {
    let id: UUID
    let name: String
    let muscleGroup: String              // muscle_group
    let defaultVariationId: UUID?        // default_variation_id
    let userId: UUID?                    // user_id — nil = curated
    let archivedAt: Date?                // archived_at
    let variations: [VariationRow]?      // embed: variations(*)
    let exerciseNotes: [ExerciseNoteRow]? // embed: exercise_notes(text)

    func toModel() -> Exercise {
        Exercise(id: id,
                 name: name,
                 muscleGroup: muscleGroup,
                 variations: (variations ?? []).map { $0.toModel() },
                 defaultVariationID: defaultVariationId,
                 isCustom: userId != nil,
                 archivedAt: archivedAt,
                 notes: exerciseNotes?.first?.text)
    }
}
```

`SupabaseDecoding.decoder` already converts snake_case and decodes ISO-8601 dates — check it does before running, and if the date strategy is missing, add `.iso8601` there rather than per-row.

- [x] **Step 4: Run the decoding tests to verify they pass**

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests/ExerciseRowDecodingTests
```

Expected: PASS, 4 tests.

- [x] **Step 5: Implement the live repository**

Replace `Pulse/Core/Data/Supabase/SupabaseExerciseRepository.swift` with:

```swift
import Foundation
import Supabase

/// Exercise catalog reads + custom-exercise writes. RLS splits both tables into
/// curated rows (`user_id is null`, visible to everyone) and the signed-in
/// user's own rows, so no query filters on ownership — `select` already returns
/// exactly what the caller may see.
struct SupabaseExerciseRepository: ExerciseRepository {
    let client: SupabaseClient

    /// Variations + the caller's private note in one round-trip. The variation
    /// embed is explicitly ordered: `variations` has no `order` column, so an
    /// unordered embed would drop a newly created variation at an arbitrary
    /// position in the picker's menu.
    private static let graphSelect =
        "*,variations!variations_exercise_id_fkey(*),exercise_notes(text)"

    /// Filters only. `order(...)` returns a `PostgrestTransformBuilder`, which no
    /// longer accepts `eq`/`neq` — so callers add every filter first and order
    /// last, via `ordered(_:)`.
    private func liveQuery() -> PostgrestFilterBuilder {
        client.from("exercises").select(Self.graphSelect)
            .is("archived_at", value: nil)
    }

    private func ordered(_ query: PostgrestFilterBuilder) -> PostgrestTransformBuilder {
        query.order("name").order("name", referencedTable: "variations")
    }

    // MARK: Reads

    func fetchCatalog() async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await ordered(liveQuery()).execute().value
        return rows.map { $0.toModel() }
    }

    func fetchExercises(muscleGroup: String) async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await ordered(
            liveQuery().eq("muscle_group", value: muscleGroup)
        ).execute().value
        return rows.map { $0.toModel() }
    }

    /// No `archived_at` filter: an archived exercise must still resolve for
    /// history and for workouts that already reference it.
    func fetchExercise(id: Exercise.ID) async throws -> Exercise? {
        let rows: [ExerciseRow] = try await client
            .from("exercises").select(Self.graphSelect)
            .eq("id", value: id.uuidString)
            .order("name", referencedTable: "variations")
            .limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func alternatives(for exerciseID: Exercise.ID) async throws -> [Exercise] {
        guard let exercise = try await fetchExercise(id: exerciseID) else { return [] }
        let rows: [ExerciseRow] = try await ordered(
            liveQuery()
                .eq("muscle_group", value: exercise.muscleGroup)
                .neq("id", value: exerciseID.uuidString)
        ).execute().value
        return rows.map { $0.toModel() }
    }

    // MARK: Writes

    /// Upserts one owned `exercises` row. `user_id` is stamped from the session
    /// (RLS rejects anything else). Nested variations are NOT diffed here —
    /// `saveVariation` owns those, one explicit statement each.
    func saveExercise(_ exercise: Exercise) async throws -> Exercise {
        let userID = try await client.auth.session.user.id
        let row = ExerciseWriteRow(
            id: exercise.id,
            userId: userID,
            name: exercise.name,
            muscleGroup: exercise.muscleGroup,
            defaultVariationId: exercise.defaultVariationID,
            archivedAt: exercise.archivedAt)
        let saved: [ExerciseRow] = try await client
            .from("exercises").upsert(row, onConflict: "id")
            .select(Self.graphSelect)
            .execute().value
        guard let model = saved.first?.toModel() else { throw RepositoryError.notFound }
        return model
    }

    func archiveExercise(id: Exercise.ID) async throws {
        try await client.from("exercises")
            .update(["archived_at": Date().ISO8601Format()])
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Also valid against a curated exercise — the `insert_own_variations`
    /// policy only requires the parent to be one the caller can see.
    func saveVariation(_ variation: Variation, exerciseID: Exercise.ID) async throws -> Variation {
        let userID = try await client.auth.session.user.id
        let row = VariationWriteRow(
            id: variation.id,
            exerciseId: exerciseID,
            userId: userID,
            name: variation.name,
            equipment: variation.equipment,
            archivedAt: variation.archivedAt)
        let saved: [VariationRow] = try await client
            .from("variations").upsert(row, onConflict: "id").select("*")
            .execute().value
        guard let model = saved.first?.toModel() else { throw RepositoryError.notFound }
        return model
    }

    func archiveVariation(id: Variation.ID) async throws {
        try await client.from("variations")
            .update(["archived_at": Date().ISO8601Format()])
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Upserts on the composite primary key. Whitespace-only clears the note.
    func saveNotes(_ text: String, for exerciseID: Exercise.ID) async throws {
        let userID = try await client.auth.session.user.id
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try await client.from("exercise_notes").delete()
                .eq("user_id", value: userID.uuidString)
                .eq("exercise_id", value: exerciseID.uuidString)
                .execute()
            return
        }
        try await client.from("exercise_notes")
            .upsert(ExerciseNoteWriteRow(userId: userID, exerciseId: exerciseID, text: trimmed),
                    onConflict: "user_id,exercise_id")
            .execute()
    }
}
```

Add the write-row DTOs to `Pulse/Core/Data/Supabase/Rows/Rows.swift`, next to the read rows:

```swift
// MARK: - Catalog writes (custom exercises)

/// `user_id` is always the signed-in user: RLS rejects any other value, so it is
/// stamped in the repository rather than carried on the domain model.
struct ExerciseWriteRow: Encodable {
    let id: UUID
    let userId: UUID
    let name: String
    let muscleGroup: String
    let defaultVariationId: UUID?
    let archivedAt: Date?
}

struct VariationWriteRow: Encodable {
    let id: UUID
    let exerciseId: UUID
    let userId: UUID
    let name: String
    let equipment: String?
    let archivedAt: Date?
}

struct ExerciseNoteWriteRow: Encodable {
    let userId: UUID
    let exerciseId: UUID
    let text: String
}
```

These encode through `SupabaseDecoding.encoder`, which applies the snake_case key strategy — confirm that file sets `keyEncodingStrategy = .convertToSnakeCase` before relying on it, and add explicit `CodingKeys` if it does not.

**Optional-column encoding is a per-column decision, not a per-struct one.** Swift's synthesized `Encodable` emits `encodeIfPresent` for Optionals, so a `nil` produces *no key* — and PostgREST derives its `ON CONFLICT DO UPDATE` SET list from the payload keys, so an absent key leaves that column **untouched**. The house pattern (`FolderWriteRow`, `WorkoutWriteRow`, `PlanEntryWriteRow` in `Rows/WriteRows.swift`) is explicit `CodingKeys` + `encode(to:)` forcing `nil` to JSON `null` so an upsert can *clear* a column. Apply it only where clearing is a real user action:

| Column | Encoding | Why |
|---|---|---|
| `default_variation_id` | force `null` | removing the default variation is a real edit; omit-and-preserve would make clearing impossible |
| `equipment` | force `null` | clearing a variation's equipment is a real edit |
| `archived_at` | **omit the key entirely** | owned exclusively by `archiveExercise`/`archiveVariation`. There is no un-archive story, so no save path may clear it — and because `Exercise.archivedAt` defaults to `nil`, forcing it to encode makes "resurrect an archived exercise" the failure mode of an ordinary rename. |

`InMemoryExerciseRepository.saveExercise` must preserve `archivedAt` from the stored row for the same reason it preserves `variations`.

- [x] **Step 6: Build and run the full unit suite**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 300 test-without-building -only-testing:PulseTests
```

Expected: BUILD SUCCEEDED and the whole unit suite passes. If `.order(_:referencedTable:)` does not exist in the pinned supabase-swift version, check the installed API surface and use the equivalent (`order("name", referencedTable:)` is available from 2.x) — do not silently drop the ordering.

- [x] **Step 7: Commit**

```bash
git add Pulse/Core/Data/Supabase/Rows/Rows.swift Pulse/Core/Data/Supabase/SupabaseExerciseRepository.swift PulseTests/Data/ExerciseRowDecodingTests.swift
git commit -m "feat(data): live custom-exercise writes and ownership-aware decoding"
```

---

## Task 5: Sample data for previews and tests

**Files:**
- Modify: `Pulse/Core/Data/Mock/SampleData.swift:20-54`

Every UI test in Task 10 needs a custom exercise that already exists, and the picker's Custom marker needs something to mark.

- [x] **Step 1: Add the custom exercise**

In `Pulse/Core/Data/Mock/SampleData.swift`, add a second factory next to `ex(_:_:_:)`:

```swift
    /// A user-created exercise: `isCustom` on the exercise and every variation,
    /// plus a note, so previews and tests cover the custom path end to end.
    private static func customEx(_ name: String, _ muscle: String,
                                 _ variationNames: [String],
                                 notes: String? = nil) -> Exercise {
        let vars = variationNames.map { Variation(name: $0, equipment: nil, isCustom: true) }
        return Exercise(name: name, muscleGroup: muscle,
                        variations: vars, defaultVariationID: vars.first?.id,
                        isCustom: true, notes: notes)
    }
```

Then append one entry to the end of the `exercises` array (after `ex("Triceps Pushdown", ...)`), inside the array literal:

```swift
        // A user-created exercise, so the custom path is exercised in previews,
        // unit tests and UI tests (Custom marker, edit/archive actions).
        customEx("Belt Squat", "Legs", ["Machine"], notes: "seat pin 4"),
```

- [x] **Step 2: Run the unit suite to catch count assertions**

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests
```

Expected: PASS. `SampleData.exercises` grows from 20 to 21 and the Legs group from 6 to 7 — if a test asserts either number, update the expected value (the comment on line 21 says "20 exercises"; change it to 21).

- [x] **Step 3: Commit**

```bash
git add Pulse/Core/Data/Mock/SampleData.swift PulseTests
git commit -m "test: seed a custom exercise in SampleData"
```

---

## Task 6: Editor intent + model

**Files:**
- Create: `Pulse/Features/ExerciseEditor/ExerciseEditorIntent.swift`
- Create: `Pulse/Features/ExerciseEditor/ExerciseEditorModel.swift`
- Create: `PulseTests/Features/ExerciseEditor/ExerciseEditorModelTests.swift`

This is the heart of the feature and where nearly all the logic lives. The three-statement save sequence is mandated by `0019`'s composite FK: a `default_variation_id` can only point at a variation that already exists on that same exercise.

- [x] **Step 1: Write the intent type**

Create `Pulse/Features/ExerciseEditor/ExerciseEditorIntent.swift`:

```swift
import Foundation

/// Why the editor is open. Drives its title, which fields are shown, and what
/// `save()` writes.
enum ExerciseEditorIntent: Equatable {
    /// Brand-new exercise. Prefills come from wherever the user was: the
    /// picker's search text and active muscle filter.
    case create(prefillName: String?, prefillMuscle: MuscleGroup?)
    /// Rename / re-group / re-note an existing custom exercise.
    case edit(Exercise)
    /// Attach a variation to any exercise, curated included. Name and muscle
    /// group are read-only.
    case addVariation(to: Exercise)

    var isCreate: Bool { if case .create = self { return true }; return false }

    var title: String {
        switch self {
        case .create:               return "New exercise"
        case .edit:                  return "Edit exercise"
        case .addVariation:          return "Add variation"
        }
    }

    var eyebrow: String {
        switch self {
        case .create:               return "CREATE EXERCISE"
        case .edit:                  return "EDIT EXERCISE"
        case .addVariation:          return "ADD VARIATION"
        }
    }
}
```

- [x] **Step 2: Write the failing model tests**

Create `PulseTests/Features/ExerciseEditor/ExerciseEditorModelTests.swift`:

```swift
import XCTest
@testable import Pulse

@MainActor
final class ExerciseEditorModelTests: XCTestCase {
    private var store: MockStore!
    private var repo: InMemoryExerciseRepository!

    override func setUp() async throws {
        store = MockStore()
        repo = InMemoryExerciseRepository(store: store)
    }

    private func model(_ intent: ExerciseEditorIntent) -> ExerciseEditorModel {
        ExerciseEditorModel(intent: intent, repo: repo, catalog: store.exercises)
    }

    // MARK: Prefill

    func testCreatePrefillsNameAndMuscleFromContext() {
        let m = model(.create(prefillName: "belt squat", prefillMuscle: .legs))
        XCTAssertEqual(m.name, "belt squat")
        XCTAssertEqual(m.muscleGroup, .legs)
    }

    func testCreateWithoutPrefillDefaultsToOther() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        XCTAssertEqual(m.name, "")
        XCTAssertEqual(m.muscleGroup, .other)
    }

    func testEditLoadsExistingValues() {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        XCTAssertEqual(m.name, existing.name)
        XCTAssertEqual(m.muscleGroup, MuscleGroup.from(catalog: existing.muscleGroup))
        XCTAssertEqual(m.notes, existing.notes ?? "")
        XCTAssertEqual(m.variations.count, existing.variations.count)
    }

    // MARK: Validation

    func testSaveDisabledUntilNameIsNonEmptyAfterTrimming() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        XCTAssertFalse(m.canSave)
        m.name = "   "
        XCTAssertFalse(m.canSave)
        m.name = "  Belt Squat  "
        XCTAssertTrue(m.canSave)
    }

    func testAddVariationIntentRequiresAVariationNameNotAnExerciseName() {
        let curated = store.exercises.first { !$0.isCustom }!
        let m = model(.addVariation(to: curated))
        XCTAssertFalse(m.canSave, "no variation typed yet")
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Smith")]
        XCTAssertTrue(m.canSave)
    }

    // MARK: Duplicate detection (warns, never blocks)

    func testDuplicateNameWarnsCaseAndWhitespaceInsensitivelyButStillSaves() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        m.name = "  bench press "
        XCTAssertEqual(m.duplicateWarning, "Bench Press")
        XCTAssertTrue(m.canSave, "a duplicate name is a warning, not an error")
    }

    func testNoDuplicateWarningForANewName() {
        let m = model(.create(prefillName: nil, prefillMuscle: nil))
        m.name = "Belt Squat Machine"
        XCTAssertNil(m.duplicateWarning)
    }

    func testEditDoesNotWarnAboutItself() {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        XCTAssertNil(m.duplicateWarning, "an exercise is not its own duplicate")
    }

    // MARK: Variation drafts

    func testAddAndRemoveVariationDrafts() {
        let m = model(.create(prefillName: "X", prefillMuscle: .chest))
        m.addVariationDraft()
        m.variations[0].name = "Barbell"
        m.addVariationDraft()
        m.variations[1].name = "Dumbbell"
        XCTAssertEqual(m.variations.count, 2)
        m.removeVariationDraft(at: 0)
        XCTAssertEqual(m.variations.map(\.name), ["Dumbbell"])
    }

    func testBlankVariationDraftsAreDroppedOnSave() async throws {
        let m = model(.create(prefillName: "Hammer Row", prefillMuscle: .back))
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: "Neutral"),
            ExerciseEditorModel.VariationDraft(name: "   "),
        ]
        let saved = try await m.save()
        XCTAssertEqual(saved.variations.map(\.name), ["Neutral"])
    }

    func testChoosingADefaultVariation() {
        let m = model(.create(prefillName: "X", prefillMuscle: .chest))
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: "A"),
            ExerciseEditorModel.VariationDraft(name: "B"),
        ]
        m.defaultVariationDraftID = m.variations[1].id
        XCTAssertEqual(m.defaultVariationDraftID, m.variations[1].id)
        // Removing the default clears it rather than leaving a dangling id.
        m.removeVariationDraft(at: 1)
        XCTAssertNil(m.defaultVariationDraftID)
    }

    // MARK: Save

    func testCreateSavesExerciseVariationsAndDefaultInOrder() async throws {
        let m = model(.create(prefillName: nil, prefillMuscle: .legs))
        m.name = "  Belt Squat  "
        m.notes = "  seat pin 4  "
        m.variations = [
            ExerciseEditorModel.VariationDraft(name: " Machine ", equipment: "Belt"),
            ExerciseEditorModel.VariationDraft(name: "Landmine"),
        ]
        m.defaultVariationDraftID = m.variations[0].id

        let saved = try await m.save()

        XCTAssertEqual(saved.name, "Belt Squat", "name is trimmed")
        XCTAssertEqual(saved.muscleGroup, MuscleGroup.legs.rawValue)
        XCTAssertTrue(saved.isCustom)
        XCTAssertEqual(saved.variations.map(\.name), ["Machine", "Landmine"])
        XCTAssertEqual(saved.variations[0].equipment, "Belt")
        XCTAssertTrue(saved.variations.allSatisfy(\.isCustom))
        XCTAssertEqual(saved.defaultVariationID, saved.variations[0].id,
                       "default must resolve to a PERSISTED variation id (0019 composite FK)")

        // Round-trips through the repository, not just the return value.
        let reloaded = try await repo.fetchExercise(id: saved.id)
        XCTAssertEqual(reloaded?.name, "Belt Squat")
        XCTAssertEqual(reloaded?.notes, "seat pin 4")
        XCTAssertEqual(reloaded?.defaultVariationID, saved.variations[0].id)
    }

    func testAddVariationToCuratedExerciseLeavesTheExerciseUntouched() async throws {
        let curated = store.exercises.first { !$0.isCustom && $0.variations.count > 1 }!
        let before = curated.variations.count
        let m = model(.addVariation(to: curated))
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Smith", equipment: "Smith machine")]

        let saved = try await m.save()

        XCTAssertFalse(saved.isCustom, "a curated exercise must not become custom")
        XCTAssertEqual(saved.variations.count, before + 1)
        XCTAssertEqual(saved.defaultVariationID, curated.defaultVariationID,
                       "the user cannot change a curated exercise's default")
        XCTAssertTrue(saved.variations.last?.isCustom == true)
    }

    func testEditRenamesWithoutDroppingVariations() async throws {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        m.name = "Belt Squat (Machine)"
        let saved = try await m.save()
        XCTAssertEqual(saved.name, "Belt Squat (Machine)")
        XCTAssertEqual(saved.variations.count, existing.variations.count)
    }

    func testNotesOnlyEditOnACuratedExercise() async throws {
        let curated = store.exercises.first { !$0.isCustom }!
        let m = model(.addVariation(to: curated))
        m.notes = "pronated grip"
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Wide")]
        _ = try await m.save()
        let reloaded = try await repo.fetchExercise(id: curated.id)
        XCTAssertEqual(reloaded?.notes, "pronated grip")
    }

    func testArchive() async throws {
        let existing = store.exercises.first { $0.isCustom }!
        let m = model(.edit(existing))
        try await m.archive()
        let reloaded = try await repo.fetchExercise(id: existing.id)
        XCTAssertNotNil(reloaded?.archivedAt)
        let catalog = try await repo.fetchCatalog()
        XCTAssertFalse(catalog.contains { $0.id == existing.id })
    }

    // MARK: Failure

    func testSaveFailureSurfacesErrorAndKeepsInput() async {
        let m = model(.create(prefillName: nil, prefillMuscle: .chest))
        m.name = "Belt Squat"
        m.variations = [ExerciseEditorModel.VariationDraft(name: "Machine")]
        store.forceError = true

        do {
            _ = try await m.save()
            XCTFail("expected the forced error to propagate")
        } catch {
            XCTAssertNotNil(m.errorText)
            XCTAssertEqual(m.name, "Belt Squat", "a failed save must never discard typing")
            XCTAssertEqual(m.variations.count, 1)
            XCTAssertFalse(m.saving)
        }
    }
}
```

- [x] **Step 3: Run to verify it fails**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

Expected: compile failure — no such type `ExerciseEditorModel`.

- [x] **Step 4: Implement the model**

Create `Pulse/Features/ExerciseEditor/ExerciseEditorModel.swift`:

```swift
import Foundation
import Observation

/// Create / edit a custom exercise, or attach a variation to any exercise.
///
/// Saving is a sequence, not one write: `0019_value_constraints_and_catalog_integrity.sql`
/// constrains `exercises.(default_variation_id, id)` as an FK against
/// `variations(id, exercise_id)`, so a default variation can only be set once
/// that variation already exists on that exercise. Hence: save the exercise,
/// save each variation, then re-save the exercise carrying the default.
@MainActor
@Observable
final class ExerciseEditorModel {
    /// One editable variation row. `id` is minted client-side and becomes the
    /// persisted variation id, so the default can be chosen before the save.
    struct VariationDraft: Identifiable, Equatable {
        var id = UUID()
        var name: String = ""
        var equipment: String? = nil
        /// Non-nil for a variation that already exists server-side.
        var existing: Variation? = nil

        var isBlank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    let intent: ExerciseEditorIntent

    var name: String = ""
    var muscleGroup: MuscleGroup = .other
    var notes: String = ""
    var variations: [VariationDraft] = []
    var defaultVariationDraftID: UUID? = nil

    private(set) var saving = false
    private(set) var errorText: String? = nil

    private let repo: any ExerciseRepository
    private let catalog: [Exercise]

    init(intent: ExerciseEditorIntent, repo: any ExerciseRepository, catalog: [Exercise]) {
        self.intent = intent
        self.repo = repo
        self.catalog = catalog

        switch intent {
        case let .create(prefillName, prefillMuscle):
            name = prefillName ?? ""
            muscleGroup = prefillMuscle ?? .other
        case let .edit(exercise):
            name = exercise.name
            muscleGroup = MuscleGroup.from(catalog: exercise.muscleGroup)
            notes = exercise.notes ?? ""
            variations = exercise.variations
                .filter { $0.archivedAt == nil }
                .map { VariationDraft(id: $0.id, name: $0.name, equipment: $0.equipment, existing: $0) }
            defaultVariationDraftID = exercise.defaultVariationID
        case let .addVariation(exercise):
            name = exercise.name
            muscleGroup = MuscleGroup.from(catalog: exercise.muscleGroup)
            notes = exercise.notes ?? ""
            // Only the new variation is editable here; existing ones are shown
            // read-only by the view, not loaded as drafts.
        }
    }

    // MARK: Derived state

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Non-blank variation drafts, in the order the user entered them.
    private var usableDrafts: [VariationDraft] { variations.filter { !$0.isBlank } }

    var canSave: Bool {
        if saving { return false }
        switch intent {
        case .addVariation: return !usableDrafts.isEmpty
        case .create, .edit: return !trimmedName.isEmpty
        }
    }

    /// The name of a same-named catalog exercise, matched case- and
    /// diacritic-insensitively against the trimmed input. Only ever a warning:
    /// two gyms can legitimately have same-named machines.
    var duplicateWarning: String? {
        guard intent.isCreate, !trimmedName.isEmpty else { return nil }
        return catalog.first {
            $0.name.compare(trimmedName,
                            options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }?.name
    }

    var canArchive: Bool {
        if case let .edit(exercise) = intent { return exercise.isCustom }
        return false
    }

    // MARK: Editing

    func addVariationDraft() { variations.append(VariationDraft()) }

    func removeVariationDraft(at index: Int) {
        guard variations.indices.contains(index) else { return }
        let removed = variations.remove(at: index)
        // Never leave the default pointing at a row that no longer exists.
        if defaultVariationDraftID == removed.id { defaultVariationDraftID = nil }
    }

    // MARK: Save

    /// Returns the persisted exercise as the repository now holds it.
    @discardableResult
    func save() async throws -> Exercise {
        saving = true
        errorText = nil
        defer { saving = false }

        do {
            let exerciseID = try await saveExerciseRow()
            for draft in usableDrafts {
                _ = try await repo.saveVariation(variation(from: draft), exerciseID: exerciseID)
            }
            try await saveDefaultVariationIfNeeded(exerciseID: exerciseID)
            try await repo.saveNotes(notes, for: exerciseID)

            guard let reloaded = try await repo.fetchExercise(id: exerciseID) else {
                throw RepositoryError.notFound
            }
            return reloaded
        } catch {
            // The Save button is the retry: input is never discarded on failure.
            errorText = "Couldn't save. Tap Save to try again."
            throw error
        }
    }

    /// `.addVariation` never writes the exercise row — the parent may be curated
    /// and therefore unwritable — so it just returns the existing id.
    private func saveExerciseRow() async throws -> Exercise.ID {
        switch intent {
        case .create:
            let created = try await repo.saveExercise(
                Exercise(name: trimmedName, muscleGroup: muscleGroup.rawValue,
                         variations: [], defaultVariationID: nil, isCustom: true))
            return created.id
        case let .edit(exercise):
            var updated = exercise
            updated.name = trimmedName
            updated.muscleGroup = muscleGroup.rawValue
            return try await repo.saveExercise(updated).id
        case let .addVariation(exercise):
            return exercise.id
        }
    }

    private func variation(from draft: VariationDraft) -> Variation {
        let equipment = draft.equipment?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Variation(
            id: draft.id,
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            equipment: (equipment?.isEmpty ?? true) ? nil : equipment,
            isCustom: true,
            archivedAt: draft.existing?.archivedAt)
    }

    /// Second exercise write, carrying the default. Skipped for `.addVariation`
    /// (the user cannot change a curated exercise's default) and when the chosen
    /// default is a draft that got dropped as blank.
    private func saveDefaultVariationIfNeeded(exerciseID: Exercise.ID) async throws {
        guard !intentIsAddVariation else { return }
        guard let chosen = defaultVariationDraftID,
              usableDrafts.contains(where: { $0.id == chosen }),
              var current = try await repo.fetchExercise(id: exerciseID)
        else { return }
        guard current.defaultVariationID != chosen else { return }
        current.defaultVariationID = chosen
        _ = try await repo.saveExercise(current)
    }

    private var intentIsAddVariation: Bool {
        if case .addVariation = intent { return true }
        return false
    }

    func archive() async throws {
        guard case let .edit(exercise) = intent else { return }
        saving = true
        errorText = nil
        defer { saving = false }
        do {
            try await repo.archiveExercise(id: exercise.id)
        } catch {
            errorText = "Couldn't archive. Tap Archive to try again."
            throw error
        }
    }
}
```

- [x] **Step 5: Run tests to verify they pass**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests/ExerciseEditorModelTests
```

Expected: PASS, 17 tests.

- [x] **Step 6: Commit**

```bash
git add Pulse/Features/ExerciseEditor PulseTests/Features/ExerciseEditor
git commit -m "feat(exercises): editor model for creating and editing exercises"
```

---

## Task 7: Editor view

**Files:**
- Create: `Pulse/Features/ExerciseEditor/ExerciseEditorView.swift`

Theme tokens only — `scripts/check-design-tokens.sh` runs in the required checks and fails on hardcoded colors or spacing. Copy the sheet chrome (grabber capsule, `StatLabel` eyebrow, `UnevenRoundedRectangle` stroke, `theme.radiusSheet`) from `ExercisePickerSheet.swift:56-92`.

- [ ] **Step 1: Write the view**

Create `Pulse/Features/ExerciseEditor/ExerciseEditorView.swift`:

```swift
import SwiftUI

/// Create / edit a custom exercise, or add a variation to any exercise. Sheet
/// chrome matches `ExercisePickerSheet`; every colour and gap is a Theme token.
struct ExerciseEditorView: View {
    @State var model: ExerciseEditorModel
    /// Called with the persisted exercise so the host can select it, push to it,
    /// or reload its catalog.
    let onSaved: (Exercise) -> Void
    let onArchived: () -> Void
    let onCancel: () -> Void

    @Environment(Theme.self) private var theme

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing[4]) {
                    if model.intent.isCreate || isEdit { nameField; muscleField }
                    variationsSection
                    notesField
                    if let errorText = model.errorText {
                        // `.body` — Hanken 400 15pt, the scale's documented style
                        // for "sentences, empty/error copy". NOT `.rowSub`, which
                        // is uppercase mono 10pt.
                        Text(errorText).pulseStyle(.body).foregroundStyle(theme.inkSoft)
                            .accessibilityIdentifier("exercise-editor-error")
                    }
                    if model.canArchive { archiveButton }
                }
                .padding(.horizontal, theme.spacing[5])
                .padding(.bottom, theme.spacing[3])
            }
            .scrollIndicators(.hidden)
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bg)
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: theme.radiusSheet,
                                   topTrailingRadius: theme.radiusSheet)
                .stroke(theme.ink, lineWidth: 2).ignoresSafeArea(edges: .bottom)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: theme.radiusSheet,
                                          topTrailingRadius: theme.radiusSheet))
        .accessibilityIdentifier("exercise-editor")
    }

    private var isEdit: Bool { if case .edit = model.intent { return true }; return false }

    private var header: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            Capsule().fill(theme.inkFaint).frame(width: 42, height: 4)
                .frame(maxWidth: .infinity).padding(.top, theme.spacing[3])
            StatLabel(model.intent.eyebrow)
                .accessibilityIdentifier("eyebrow-\(model.intent.eyebrow)")
            Text(model.intent.title).pulseStyle(.h1).foregroundStyle(theme.ink)
        }
        .padding(.horizontal, theme.spacing[5]).padding(.bottom, theme.spacing[3])
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            StatLabel("NAME")
            TextField("Exercise name", text: $model.name)
                .foregroundStyle(theme.ink)
                .padding(theme.spacing[3])
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.inkFaint, lineWidth: 2))
                .accessibilityIdentifier("exercise-editor-name")
            if let dup = model.duplicateWarning {
                Text("\(dup) already exists.")
                    .pulseStyle(.body).foregroundStyle(theme.inkSoft)
                    .accessibilityIdentifier("exercise-editor-duplicate")
            }
        }
    }

    private var muscleField: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            StatLabel("MUSCLE GROUP")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: theme.spacing[1]) {
                    ForEach(MuscleGroup.allCases) { group in
                        PillChip(label: group.rawValue,
                                 selected: model.muscleGroup == group,
                                 fill: theme.accent, onFill: theme.onAccent) {
                            model.muscleGroup = group
                        }
                        .accessibilityIdentifier("exercise-editor-muscle-\(group.rawValue)")
                    }
                }
            }
        }
    }

    private var variationsSection: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            StatLabel("VARIATIONS")
            ForEach(Array(model.variations.enumerated()), id: \.element.id) { index, draft in
                variationRow(index: index, draft: draft)
            }
            Button {
                model.addVariationDraft()
            } label: {
                HStack(spacing: theme.spacing[1]) {
                    Image(systemName: "plus").pulseStyle(.iconSmall)
                    Text("Add variation").pulseStyle(.rowName)
                }
                .foregroundStyle(theme.accent)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exercise-editor-add-variation")
        }
    }

    private func variationRow(index: Int, draft: ExerciseEditorModel.VariationDraft) -> some View {
        HStack(spacing: theme.spacing[2]) {
            VStack(spacing: theme.spacing[1]) {
                TextField("Variation", text: $model.variations[index].name)
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("exercise-editor-variation-name-\(index)")
                TextField("Equipment (optional)",
                          text: Binding(get: { model.variations[index].equipment ?? "" },
                                        set: { model.variations[index].equipment = $0 }))
                    .foregroundStyle(theme.inkSoft)
                    .accessibilityIdentifier("exercise-editor-variation-equipment-\(index)")
            }
            // Default marker — hidden for .addVariation, where the parent's
            // default belongs to a row the user may not own.
            if !isAddVariation {
                Button {
                    model.defaultVariationDraftID =
                        model.defaultVariationDraftID == draft.id ? nil : draft.id
                } label: {
                    Image(systemName: model.defaultVariationDraftID == draft.id
                          ? "star.fill" : "star")
                        .foregroundStyle(model.defaultVariationDraftID == draft.id
                                         ? theme.accent : theme.inkFaint)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("exercise-editor-variation-default-\(index)")
            }
            Button {
                model.removeVariationDraft(at: index)
            } label: {
                Image(systemName: "trash").foregroundStyle(theme.inkSoft)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exercise-editor-variation-remove-\(index)")
        }
        .padding(theme.spacing[3])
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.inkFaint, lineWidth: 1))
    }

    private var isAddVariation: Bool {
        if case .addVariation = model.intent { return true }
        return false
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            StatLabel("NOTES")
            TextField("Setup cues", text: $model.notes, axis: .vertical)
                .lineLimit(3...6)
                .foregroundStyle(theme.ink)
                .padding(theme.spacing[3])
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.inkFaint, lineWidth: 2))
                .accessibilityIdentifier("exercise-editor-notes")
        }
    }

    private var archiveButton: some View {
        Button("Archive exercise") {
            Task {
                try? await model.archive()
                if model.errorText == nil { onArchived() }
            }
        }
        .buttonStyle(PressableButtonStyle(variant: .secondary, size: .md))
        .accessibilityIdentifier("exercise-editor-archive")
    }

    private var footer: some View {
        HStack(spacing: theme.spacing[2]) {
            Button("Cancel", action: onCancel)
                .buttonStyle(PressableButtonStyle(variant: .secondary, size: .md))
                .accessibilityIdentifier("exercise-editor-cancel")
            Button("Save") {
                Task {
                    if let saved = try? await model.save() { onSaved(saved) }
                }
            }
            .buttonStyle(PressableButtonStyle(variant: .primary, size: .md))
            .disabled(!model.canSave)
            .accessibilityIdentifier("exercise-editor-save")
        }
        .padding(theme.spacing[5])
    }
}

#Preview {
    let store = MockStore()
    return ExerciseEditorView(
        model: ExerciseEditorModel(
            intent: .create(prefillName: "Belt Squat", prefillMuscle: .legs),
            repo: InMemoryExerciseRepository(store: store),
            catalog: store.exercises),
        onSaved: { _ in }, onArchived: {}, onCancel: {})
        .environment(Theme())
}
```

- [ ] **Step 2: Regenerate the project and build**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

Expected: BUILD SUCCEEDED. If `PillChip`, `StatLabel`, `PressableButtonStyle` or `pulseStyle` variants differ from what is used above, match the real API in `Pulse/Core/DesignSystem` rather than inventing tokens.

- [ ] **Step 3: Verify no hardcoded design values**

```bash
scripts/check-design-tokens.sh
```

Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add Pulse/Features/ExerciseEditor/ExerciseEditorView.swift
git commit -m "feat(exercises): exercise editor sheet"
```

---

## Task 8: Picker entry point + archived filtering + Custom marker

**Files:**
- Modify: `Pulse/Features/Builders/ExercisePickerLogic.swift`
- Modify: `Pulse/Features/Builders/ExercisePickerSheet.swift`
- Modify: `Pulse/Features/Builders/WorkoutBuilderView.swift`
- Modify: `Pulse/Features/ActiveWorkout/Sheets/SwapSheet.swift`
- Test: `PulseTests/Features/Builders/ExercisePickerLogicTests.swift`

The picker sheet stays a dumb view: it takes an **optional** `onCreate` callback and only renders the create row when one is supplied. Hosts own the editor sheet and the catalog reload. Optional keeps every existing construction site (and the previews) compiling.

- [ ] **Step 1: Write the failing logic test**

Append to `PulseTests/Features/Builders/ExercisePickerLogicTests.swift`:

```swift
func testSelectableVariationsExcludeArchivedOnes() {
    let live = Variation(name: "Barbell")
    let archived = Variation(name: "Retired", isCustom: true,
                             archivedAt: Date(timeIntervalSince1970: 1))
    let ex = Exercise(name: "Bench Press", muscleGroup: "Chest",
                      variations: [live, archived], defaultVariationID: live.id)
    XCTAssertEqual(ExercisePickerLogic.selectableVariations(ex).map(\.name), ["Barbell"])
}

func testSelectableVariationsKeepsOrder() {
    let a = Variation(name: "A"), b = Variation(name: "B")
    let ex = Exercise(name: "X", muscleGroup: "Chest", variations: [a, b])
    XCTAssertEqual(ExercisePickerLogic.selectableVariations(ex).map(\.name), ["A", "B"])
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

Expected: compile failure — no `selectableVariations` member.

- [ ] **Step 3: Add the filter to the logic type**

Add to `Pulse/Features/Builders/ExercisePickerLogic.swift`:

```swift
    /// Variations a user may still choose. Archived ones are filtered here
    /// rather than in the query, so a workout or logged set that already
    /// references one still renders its name.
    static func selectableVariations(_ exercise: Exercise) -> [Variation] {
        exercise.variations.filter { $0.archivedAt == nil }
    }
```

- [ ] **Step 4: Use it in the sheet, and add the create row + Custom marker**

In `ExercisePickerSheet.swift`:

1. Add the optional callback next to the other stored properties (after `preselect`):

```swift
    /// Supplied by hosts that can present the editor. When nil, no create row
    /// is shown — keeps read-only picker hosts unchanged.
    var onCreate: ((_ prefillName: String, _ prefillMuscle: String?) -> Void)? = nil
```

2. Replace every `ex.variations.count > 1` test and the `ForEach(ex.variations)` loop with the filtered list. In `row(_:)`:

```swift
            let selectable = ExercisePickerLogic.selectableVariations(ex)
```

then use `selectable.count > 1` in place of `ex.variations.count > 1` (three sites: the `.replace` branch, the `isSel` disclosure, and `variationPicker`), and in `variationPicker(_:)` iterate `ExercisePickerLogic.selectableVariations(ex)` instead of `ex.variations`.

3. Add the Custom marker inside `row(_:)`'s label `HStack`, immediately after the name `Text`:

```swift
                    if ex.isCustom {
                        // `.monoBadge` is the scale's documented style for
                        // "PR/NEW pills, index badges" — exactly this job.
                        Text("CUSTOM").pulseStyle(.monoBadge).foregroundStyle(theme.inkSoft)
                            .accessibilityIdentifier("picker-custom-\(ex.name)")
                    }
```

4. Add the create row. Define it next to `footer`:

```swift
    @ViewBuilder private var createRow: some View {
        if let onCreate {
            Button {
                onCreate(search, active.count == 1 ? active.first : nil)
            } label: {
                HStack(spacing: theme.spacing[2]) {
                    Image(systemName: "plus.circle").pulseStyle(.iconMedium)
                        .foregroundStyle(theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Can't find it?").pulseStyle(.rowSub).foregroundStyle(theme.inkSoft)
                        Text(search.isEmpty ? "Create exercise" : "Create \u{201C}\(search)\u{201D}")
                            .pulseStyle(.rowName).foregroundStyle(theme.ink)
                    }
                    Spacer()
                }
                .padding(theme.spacing[3])
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(theme.inkFaint, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("picker-create-exercise")
        }
    }
```

Render it at the end of **both** list bodies so it is reachable in sectioned and alphabetical modes: append `createRow` after the `ForEach` inside `sectionedList`'s `VStack`, and after the `ForEach` inside `alphabeticalList`'s `LazyVStack`.

- [ ] **Step 5: Wire the builder host**

In `WorkoutBuilderView.swift`, where `ExercisePickerSheet` is constructed, pass the callback and present the editor. Add the state:

```swift
    @State private var editorIntent: ExerciseEditorIntent?
```

Pass to the picker:

```swift
                onCreate: { prefillName, prefillMuscle in
                    editorIntent = .create(
                        prefillName: prefillName.isEmpty ? nil : prefillName,
                        prefillMuscle: prefillMuscle.map { MuscleGroup.from(catalog: $0) })
                },
```

and present the editor as a sheet **at the same level as the picker sheet, not nested inside it** (a nested `.sheet` silently fails to present — see the XCUITest gotchas):

```swift
        .sheet(item: $editorIntent) { intent in
            ExerciseEditorView(
                model: ExerciseEditorModel(intent: intent,
                                           repo: model.catalogRepository,
                                           catalog: model.catalog.flatMap(\.exercises)),
                onSaved: { saved in
                    editorIntent = nil
                    Task {
                        await model.loadCatalog()
                        model.select(exerciseID: saved.id, variationID: saved.defaultVariationID)
                    }
                },
                onArchived: { editorIntent = nil; Task { await model.loadCatalog() } },
                onCancel: { editorIntent = nil })
        }
```

`ExerciseEditorIntent` must be `Identifiable` for `.sheet(item:)`. Add to `ExerciseEditorIntent.swift`:

```swift
extension ExerciseEditorIntent: Identifiable {
    /// Stable enough for sheet presentation: the intent changes only when the
    /// user opens a different editor.
    var id: String {
        switch self {
        case let .create(name, muscle):  return "create-\(name ?? "")-\(muscle?.rawValue ?? "")"
        case let .edit(exercise):         return "edit-\(exercise.id.uuidString)"
        case let .addVariation(exercise): return "addvar-\(exercise.id.uuidString)"
        }
    }
}
```

`WorkoutBuilderModel` needs to expose two things it currently keeps private — add them:

```swift
    /// The catalog repository, so hosts can build an editor model without a
    /// second injection path.
    var catalogRepository: any ExerciseRepository { catalogRepo }

    /// Select a freshly created exercise so the user keeps building without
    /// having to find it again.
    func select(exerciseID: Exercise.ID, variationID: Variation.ID?) {
        add(picks: [PickedExercise(id: exerciseID, variationID: variationID)])
    }
```

Check the real name of the existing add-picks method in `WorkoutBuilderModel` (around line 115) and call that instead of `add(picks:)` if it differs — do not add a duplicate path.

- [ ] **Step 6: Wire the swap sheet host**

In `SwapSheet.swift`, add the same callback. `SwapSheet` is a `View` with only `model: ActiveWorkoutModel`, so hold the intent locally:

```swift
    @State private var editorIntent: ExerciseEditorIntent?
```

Pass `onCreate:` to `ExercisePickerSheet` exactly as in Step 5, and attach the same `.sheet(item: $editorIntent)`, with `onSaved:` doing:

```swift
                onSaved: { saved in
                    editorIntent = nil
                    Task {
                        await model.loadCatalog()
                        model.swap(exerciseIndex: exIdx, toCatalogID: saved.id,
                                   variationID: saved.defaultVariationID)
                    }
                },
```

`ActiveWorkoutModel` must expose its exercise repository the same way `WorkoutBuilderModel` does — add a `catalogRepository` computed property to it if one is not already public.

- [ ] **Step 7: Run the tests and build**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests
```

Expected: BUILD SUCCEEDED, whole unit suite passes including the two new logic tests.

- [ ] **Step 8: Commit**

```bash
git add Pulse/Features/Builders Pulse/Features/ActiveWorkout/Sheets/SwapSheet.swift Pulse/Features/ExerciseEditor/ExerciseEditorIntent.swift PulseTests/Features/Builders/ExercisePickerLogicTests.swift
git commit -m "feat(builders): create an exercise from the picker and swap sheet"
```

---

## Task 9: Library and exercise-detail entry points

**Files:**
- Modify: `Pulse/Features/Library/LibraryRoute.swift`
- Modify: `Pulse/Features/Library/CreateChooserSheet.swift`
- Modify: `Pulse/Features/Library/LibraryView.swift`
- Modify: `Pulse/Features/ExerciseDetail/ExerciseDetailModel.swift`
- Modify: `Pulse/Features/ExerciseDetail/ExerciseDetailView.swift`

- [ ] **Step 1: Add the route**

In `LibraryRoute.swift`, add the case and its marker:

```swift
    case exerciseCreate
```

and in `marker`:

```swift
        case .exerciseCreate:         return "builder:exercise"
```

- [ ] **Step 2: Add the chooser option**

In `CreateChooserSheet.swift`, after the Folder option:

```swift
            option(icon: "dumbbell.fill", tile: theme.inkFaint, glyph: theme.ink,
                   name: "Exercise", sub: "A movement your gym has and we don't",
                   id: "create.exercise") { onPick(.exerciseCreate) }
```

- [ ] **Step 3: Route it in LibraryView**

In `LibraryView.swift`'s route switch (alongside `case .folderCreate:`), present the editor and push to the saved exercise:

```swift
        case .exerciseCreate:
            ExerciseEditorView(
                model: ExerciseEditorModel(intent: .create(prefillName: nil, prefillMuscle: nil),
                                           repo: model.exerciseRepository,
                                           catalog: model.catalogExercises),
                onSaved: { saved in
                    model.route = .exerciseDetail(id: saved.id.uuidString)
                    Task { await model.load() }
                },
                onArchived: { model.route = nil },
                onCancel: { model.route = nil })
```

Match the surrounding cases' actual presentation and dismissal idiom — read the switch first; if the other cases render a destination view for a `NavigationStack` push rather than setting `model.route`, follow that instead. `LibraryModel` needs `exerciseRepository` and `catalogExercises` accessors if it does not already expose the catalog it renders in BROWSE EXERCISES; add them rather than injecting a second repository.

- [ ] **Step 4: Add the Custom marker to Library's browse rows**

In `LibraryView.swift`, where a browse-exercise row renders its name (near the `StatLabel("\(group.muscle) · \(group.items.count)")` block), add the same marker used in the picker:

```swift
                            if item.isCustom {
                                Text("CUSTOM").pulseStyle(.monoBadge)
                                    .foregroundStyle(theme.inkSoft)
                            }
```

If the row's item type is a Library-specific view model rather than `Exercise`, thread an `isCustom` flag onto it in `LibraryModels.swift` and populate it where the model maps catalog exercises.

- [ ] **Step 5: Add the detail-screen actions**

In `ExerciseDetailModel.swift`, add write paths (the model already holds `exerciseRepo`):

```swift
    /// The editor needs the same repository and the loaded exercise; exposed so
    /// the view can build an editor model without a second injection path.
    var editorRepository: any ExerciseRepository { exerciseRepo }

    /// Re-read after the editor saves so notes / new variations show immediately.
    func reloadAfterEdit() async { await load() }
```

Use the real name of this model's loading method (it may be `load()`, `refresh()` or similar — check before writing).

In `ExerciseDetailView.swift`, add a toolbar or action row offering:
- **Add variation** — always available: `.addVariation(to: exercise)`.
- **Edit** and **Archive** — only when `exercise.isCustom`: `.edit(exercise)`.
- Notes are edited inside the editor, so no separate control is needed.

```swift
    @State private var editorIntent: ExerciseEditorIntent?
```

```swift
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let exercise = model.exercise {
                            Button("Add variation") {
                                editorIntent = .addVariation(to: exercise)
                            }
                            if exercise.isCustom {
                                Button("Edit exercise") { editorIntent = .edit(exercise) }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("exdetail.menu")
                }
            }
            .sheet(item: $editorIntent) { intent in
                ExerciseEditorView(
                    model: ExerciseEditorModel(intent: intent,
                                               repo: model.editorRepository,
                                               catalog: []),
                    onSaved: { _ in
                        editorIntent = nil
                        Task { await model.reloadAfterEdit() }
                    },
                    onArchived: { editorIntent = nil; dismiss() },
                    onCancel: { editorIntent = nil })
            }
```

`catalog: []` here is deliberate: duplicate warnings only apply to `.create`, and this screen never creates.

Also render the note when present, above the history list:

```swift
                if let notes = model.exercise?.notes, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: theme.spacing[1]) {
                        StatLabel("NOTES")
                        Text(notes).pulseStyle(.body).foregroundStyle(theme.inkSoft)
                            .accessibilityIdentifier("exdetail.notes")
                    }
                }
```

- [ ] **Step 6: Build and run the unit suite**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseTests
```

Expected: BUILD SUCCEEDED, unit suite passes. Existing Library route tests may assert an exhaustive marker list — add `builder:exercise` where they do.

- [ ] **Step 7: Commit**

```bash
git add Pulse/Features/Library Pulse/Features/ExerciseDetail PulseTests
git commit -m "feat(library): create exercises from Library and manage them from detail"
```

---

## Task 10: Acceptance UI tests

**Files:**
- Create: `PulseUITests/CustomExerciseFlowUITests.swift`

Every identifier below was read off the current code — `-uiMock` (not `-useMock`), `app.tabBars.buttons["Library"]`, `library.h1`, `library.create`, `chip.exercises`, `library.exercise.<name>`, `exdetail.pill.<label>`, `picker-row-<name>`, `exercise-search`. Do not substitute guesses.

Two constraints these tests are built around:

1. **XCUITest does not auto-scroll a SwiftUI `ScrollView`** (see the comment in `CreateWizardUITests.swift:41-43`). The create row sits at the end of the picker list, so every test that needs it types a search term first — which narrows the list to nothing and brings the row on-screen. That is also the real user path.
2. **Keep these date-independent.** Nothing here starts a workout, so none of it depends on which workout "today" resolves to.

- [ ] **Step 1: Write the acceptance tests**

Create `PulseUITests/CustomExerciseFlowUITests.swift`:

```swift
import XCTest

/// Acceptance coverage for the five spec criteria of custom exercises and
/// variations. Navigation identifiers mirror LibraryTabTests / ExerciseDetailUITests
/// / CreateWizardUITests — reuse, don't invent.
final class CustomExerciseFlowUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"]   // pin to the in-memory mock world
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 5))
        return app
    }

    /// Library → Exercises chip → the named exercise's detail screen.
    private func openExercise(_ app: XCUIApplication, _ name: String) {
        let chip = app.buttons["chip.exercises"]
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        chip.tap()
        let row = app.buttons["library.exercise.\(name)"]
        XCTAssertTrue(row.waitForExistence(timeout: 8), "row \(name) should exist")
        row.tap()
        XCTAssertTrue(app.staticTexts["exdetail.title"].waitForExistence(timeout: 8))
    }

    /// The full wizard path to a workout editor with the exercise picker open —
    /// the same sequence CreateWizardUITests uses.
    private func openExercisePicker(_ app: XCUIApplication) {
        app.buttons["library.create"].tap()
        let workoutPick = app.buttons["create.workout"]
        XCTAssertTrue(workoutPick.waitForExistence(timeout: 5))
        workoutPick.tap()

        let name = app.textFields["wizard.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Custom Exercise WO")
        app.buttons["wizard.continue"].tap()          // → Targets
        app.buttons["wizard.target-Chest"].tap()
        app.buttons["wizard.continue"].tap()          // → Schedule
        app.buttons["wizard.repeat-day-1"].tap()
        app.buttons["wizard.continue"].tap()          // → Folder
        app.buttons["wizard.folder.root"].tap()
        app.buttons["wizard.continue"].tap()          // Create → editor

        XCTAssertTrue(app.textFields["workout-name"].waitForExistence(timeout: 5))
        app.buttons["add-exercise"].tap()
        XCTAssertTrue(app.staticTexts["eyebrow-ADD EXERCISE"].waitForExistence(timeout: 5))
    }

    /// Search narrows the list to nothing, which also scrolls the create row into
    /// view (XCUITest will not scroll a SwiftUI ScrollView by itself).
    private func tapCreateRow(_ app: XCUIApplication, searching term: String) {
        let search = app.textFields["exercise-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText(term)
        let createRow = app.buttons["picker-create-exercise"]
        XCTAssertTrue(createRow.waitForExistence(timeout: 5))
        createRow.tap()
        XCTAssertTrue(app.otherElements["exercise-editor"].waitForExistence(timeout: 5))
    }

    // MARK: AC1 — create from the picker, prefilled, and it lands selected

    func testCreateFromPickerPrefillsSearchTextAndAddsToTheWorkout() {
        let app = launch()
        openExercisePicker(app)
        tapCreateRow(app, searching: "Belt Squat Machine")

        XCTAssertEqual(app.textFields["exercise-editor-name"].value as? String,
                       "Belt Squat Machine", "the search text prefills the name")

        app.buttons["exercise-editor-save"].tap()

        // Saved, picked, and added to the workout under construction.
        XCTAssertTrue(app.buttons["exercise-row-Belt Squat Machine"]
            .waitForExistence(timeout: 8))
    }

    // MARK: AC2 — create from Library, appears under Browse Exercises

    func testCreateFromLibraryAppearsInBrowseExercises() {
        let app = launch()
        app.buttons["library.create"].tap()
        let pick = app.buttons["create.exercise"]
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        pick.tap()

        let name = app.textFields["exercise-editor-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Hip Thrust Machine")
        app.buttons["exercise-editor-muscle-Legs"].tap()
        app.buttons["exercise-editor-save"].tap()

        // Saving pushes the new exercise's detail screen.
        XCTAssertTrue(app.staticTexts["exdetail.title"].waitForExistence(timeout: 8))
        app.buttons["exdetail.back"].tap()

        let chip = app.buttons["chip.exercises"]
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        chip.tap()
        XCTAssertTrue(app.buttons["library.exercise.Hip Thrust Machine"]
            .waitForExistence(timeout: 8))
    }

    // MARK: AC3 — a custom variation on a CURATED exercise

    func testAddVariationToCuratedExerciseShowsAsAVariationPill() {
        let app = launch()
        openExercise(app, "Bench Press")   // curated, 3 variations

        app.buttons["exdetail.menu"].tap()
        app.buttons["Add variation"].tap()
        XCTAssertTrue(app.otherElements["exercise-editor"].waitForExistence(timeout: 5))

        app.buttons["exercise-editor-add-variation"].tap()
        let field = app.textFields["exercise-editor-variation-name-0"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("Smith")
        app.buttons["exercise-editor-save"].tap()

        // The detail screen re-reads and renders the new variation as a pill.
        XCTAssertTrue(app.buttons["exdetail.pill.Smith"].waitForExistence(timeout: 8))
    }

    // MARK: AC4 — notes on a curated exercise persist and re-read

    func testNotesOnCuratedExercisePersist() {
        let app = launch()
        openExercise(app, "Bench Press")

        app.buttons["exdetail.menu"].tap()
        app.buttons["Add variation"].tap()
        XCTAssertTrue(app.otherElements["exercise-editor"].waitForExistence(timeout: 5))

        app.buttons["exercise-editor-add-variation"].tap()
        let variation = app.textFields["exercise-editor-variation-name-0"]
        XCTAssertTrue(variation.waitForExistence(timeout: 5))
        variation.tap(); variation.typeText("Wide")

        let notes = app.textFields["exercise-editor-notes"]
        if !notes.isHittable { app.swipeUp() }   // the editor body is a ScrollView
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        notes.tap(); notes.typeText("seat pin 4")

        app.buttons["exercise-editor-save"].tap()

        XCTAssertTrue(app.staticTexts["exdetail.notes"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["exdetail.notes"].label, "seat pin 4")
    }

    // MARK: AC5 — archiving hides it from pick lists

    func testArchivedCustomExerciseLeavesThePicker() {
        let app = launch()
        // "Belt Squat" is SampleData's seeded custom exercise.
        openExercise(app, "Belt Squat")

        app.buttons["exdetail.menu"].tap()
        app.buttons["Edit exercise"].tap()
        XCTAssertTrue(app.otherElements["exercise-editor"].waitForExistence(timeout: 5))
        app.buttons["exercise-editor-archive"].tap()

        // Gone from Library's browse list…
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 8))
        app.buttons["chip.exercises"].tap()
        XCTAssertFalse(app.buttons["library.exercise.Belt Squat"].waitForExistence(timeout: 3),
                       "an archived exercise must not appear in Library browse")

        // …and gone from the picker.
        openExercisePicker(app)
        let search = app.textFields["exercise-search"]
        search.tap(); search.typeText("Belt Squat")
        XCTAssertFalse(app.buttons["picker-row-Belt Squat"].waitForExistence(timeout: 3),
                       "an archived exercise must not appear in pick lists")
    }
}
```

- [ ] **Step 2: Add the two identifiers these tests depend on**

The tests above reference identifiers Tasks 7–9 must actually emit. Confirm each exists before running, and add it if not:

| Identifier | Emitted by |
|---|---|
| `exercise-editor` | `ExerciseEditorView` root (Task 7) |
| `exercise-editor-name` / `-notes` / `-save` / `-cancel` / `-archive` / `-add-variation` | `ExerciseEditorView` (Task 7) |
| `exercise-editor-muscle-<MuscleGroup>` | `ExerciseEditorView` muscle chips (Task 7) |
| `exercise-editor-variation-name-<index>` | `ExerciseEditorView` variation rows (Task 7) |
| `picker-create-exercise` | `ExercisePickerSheet.createRow` (Task 8) |
| `create.exercise` | `CreateChooserSheet` (Task 9) |
| `exdetail.menu` | `ExerciseDetailView` toolbar menu (Task 9) |
| `exdetail.notes` | `ExerciseDetailView` notes block (Task 9) |

`library.exercise.<name>` and `exdetail.pill.<label>` already exist — `LibraryView` and `ExerciseDetailView` emit them today, so custom exercises and custom variations get them for free.

- [ ] **Step 3: Run the UI tests**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO test-without-building -only-testing:PulseUITests/CustomExerciseFlowUITests
```

Expected: 5 tests pass. Failures and their real causes:
- **Editor sheet never appears** → the `.sheet(item:)` is nested inside the picker's `.sheet`; it must be a sibling at the top level of the host view.
- **A row will not tap** → it needs `.contentShape(Rectangle())` (already applied to `createRow`).
- **A field is not hittable** → it is below the fold; XCUITest will not scroll a SwiftUI `ScrollView`, so `app.swipeUp()` first (as `testNotesOnCuratedExercisePersist` does).
- **`Add variation` / `Edit exercise` menu items not found** → `Menu` items are matched by label; assert on `app.buttons["Add variation"]` only after the menu is open.

- [ ] **Step 4: Run the whole UI suite — these flows touch shared surfaces**

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 3 -test-timeouts-enabled YES -maximum-test-execution-time-allowance 300 test-without-building -only-testing:PulseUITests
```

Expected: the full suite passes (71+ tests). `LibraryTabTests.testBrowseExercisesShowsCatalog` and `ExerciseDetailUITests` are the likeliest casualties of the Custom marker and the new toolbar menu — fix the source, not the assertion, unless the assertion genuinely encoded old behaviour.

- [ ] **Step 5: Commit**

```bash
git add PulseUITests/CustomExerciseFlowUITests.swift
git commit -m "test(ui): acceptance coverage for custom exercises and variations"
```

---

## Task 11: Full verification and PR

**Files:**
- Create: `.agent-loop/runs/<run-id>/verification.md` (record command output, per `.agent-loop/checks.yml`)

- [ ] **Step 1: Run every required check**

```bash
xcodegen generate && xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" build-for-testing
```

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 300 test-without-building -only-testing:PulseTests
```

```bash
xcodebuild -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)" -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 3 -test-timeouts-enabled YES -maximum-test-execution-time-allowance 300 test-without-building -only-testing:PulseUITests
```

```bash
scripts/check-migration-versions.sh && scripts/check-design-tokens.sh
```

Expected: the build, unit-test, UI-test and these two guard scripts all green **locally**. The `supabase start && supabase db reset && scripts/ci-rls-smoke.sh` half of the `migrations` check cannot run here (no Docker) and is verified by CI's `migration-checks` job.

Record the actual output in `verification.md` — do not paraphrase, and do not claim a pass you have not seen. State explicitly that the Supabase half of the migrations check was deferred to CI.

- [ ] **Step 2: Re-check `main` and rebase if it moved**

```bash
git fetch origin && git rev-list --count HEAD..origin/main
```

If non-zero, `git rebase origin/main` and re-run Step 1.

- [ ] **Step 3: Open the PR**

```bash
git push -u origin feature/custom-exercises-and-variations
```

Use the repo PR template. The body must call out, for the reviewer:
- **`0022_custom_exercises.sql` is not applied to the live project.** Migrations do not auto-apply; the SQL is idempotent and must be pasted into the Supabase dashboard SQL editor. Until then the app will fail catalog reads with "Could not find column ... in the schema cache".
- The catalog tables stop being read-only — point the reviewer at the new RLS policies and the smoke cases that cover them.
- Resume-after-kill compatibility: tolerant decoders instead of an `ActiveSessionSnapshot` version bump, with the reason.

- [ ] **Step 4: File the follow-up backlog issues**

Per the spec's out-of-scope list, one issue each: unarchive UI, sharing/promoting custom exercises, reordering curated variations, tracking types. Link them to this story.

---

## Notes on things this plan deliberately does not do

- **No `CachedReadRepositories` work.** The exercise catalog is not part of the offline read cache today, and adding it is a separate concern.
- **No Watch editor.** `PulseWatch` reads through the same repositories, so custom exercises appear there with no changes.
- **No `ActiveSessionSnapshot.currentVersion` bump.** Task 2's tolerant decoders make it unnecessary, and bumping it would discard in-progress workouts across the update.
