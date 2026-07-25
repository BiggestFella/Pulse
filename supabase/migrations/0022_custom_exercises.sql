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
-- Migration file only — applying to the live project is a manual, human-gated step.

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
  using (user_id is null or (select auth.uid()) = user_id);

drop policy if exists "insert_own_exercises" on exercises;
create policy "insert_own_exercises" on exercises
  for insert
  to authenticated
  with check ((select auth.uid()) = user_id);

-- USING and WITH CHECK both required: a row can neither be updated out of
-- ownership nor a curated row updated into it.
drop policy if exists "update_own_exercises" on exercises;
create policy "update_own_exercises" on exercises
  for update
  to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "delete_own_exercises" on exercises;
create policy "delete_own_exercises" on exercises
  for delete
  to authenticated
  using ((select auth.uid()) = user_id);

-- ── 4. variations RLS ───────────────────────────────────────────────────────
-- Writes additionally require exercise_id to point at an exercise the caller
-- can see — curated or their own (the 0016 reference-ownership pattern). This
-- is what allows attaching a custom variation to a curated exercise.
drop policy if exists "read_variations" on variations;
create policy "read_variations" on variations
  for select
  to authenticated
  using (user_id is null or (select auth.uid()) = user_id);

drop policy if exists "insert_own_variations" on variations;
create policy "insert_own_variations" on variations
  for insert
  to authenticated
  with check (
    (select auth.uid()) = user_id
    and exists (select 1 from exercises e
                where e.id = exercise_id
                  and (e.user_id is null or e.user_id = (select auth.uid())))
  );

drop policy if exists "update_own_variations" on variations;
create policy "update_own_variations" on variations
  for update
  to authenticated
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and exists (select 1 from exercises e
                where e.id = exercise_id
                  and (e.user_id is null or e.user_id = (select auth.uid())))
  );

drop policy if exists "delete_own_variations" on variations;
create policy "delete_own_variations" on variations
  for delete
  to authenticated
  using ((select auth.uid()) = user_id);

-- ── 5. exercise_notes RLS ───────────────────────────────────────────────────
-- WITH CHECK needs the same visible-parent `exists` clause as the variations
-- policies above: a note is keyed to an exercise_id, and without this check a
-- user could note (or, via the shared for-all policy, silently overwrite) an
-- exercise_id belonging to another user's private exercise, which the
-- exercise_id FK's existence check alone would not prevent (FK checks run as
-- table owner and bypass RLS, same 0016 rationale).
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
