-- BAK-224: the schema had zero indexes. Every app query filters on an
-- unindexed FK, and the FK-walking RLS policies (own_set_specs joins three
-- tables per row) re-run those scans on every statement. Stats/PR/History
-- aggregate a user's entire session_sets history, so cost grows linearly with
-- exactly the thing the app exists to accumulate.
--
-- Part 1 adds explicit btree indexes on every FK / filter column. Part 2
-- rewrites the REMAINING policies (those not already recreated by 0016) to
-- use `(select auth.uid())` — Postgres evaluates the bare form once per row;
-- the subselect form is evaluated once per statement (initplan).
--
-- Plain CREATE INDEX (not CONCURRENTLY) so the file stays transactional for
-- `supabase db push`; current table sizes are tiny, so the brief locks are
-- fine. Migration file only — applying to the live project is a manual,
-- human-gated step.

-- ── Part 1: indexes ──────────────────────────────────────────────────────────

-- sessions: History/Stats list a user's sessions newest-first; workout_id
-- feeds the ON DELETE SET NULL scan when a template is deleted (0015).
create index if not exists idx_sessions_user_id_started_at on sessions (user_id, started_at desc);
create index if not exists idx_sessions_workout_id on sessions (workout_id);

-- session_sets: the hot table — embedded on every session read, aggregated by
-- exercise for PRs/Exercise Detail, and RLS-walked via session_id.
create index if not exists idx_session_sets_session_id on session_sets (session_id);
create index if not exists idx_session_sets_exercise_id on session_sets (exercise_id);
create index if not exists idx_session_sets_variation_id on session_sets (variation_id);

-- programs / workouts: graph reads and the folder tree.
create index if not exists idx_programs_user_id on programs (user_id);
create index if not exists idx_programs_folder_id on programs (folder_id);
create index if not exists idx_workouts_program_id on workouts (program_id);
create index if not exists idx_workouts_folder_id on workouts (folder_id);

-- workout template children (embedded selects + FK-walking RLS).
create index if not exists idx_workout_exercises_workout_id on workout_exercises (workout_id);
create index if not exists idx_workout_exercises_exercise_id on workout_exercises (exercise_id);
create index if not exists idx_workout_exercises_variation_id on workout_exercises (variation_id);
create index if not exists idx_set_specs_workout_exercise_id on set_specs (workout_exercise_id);

-- catalog.
create index if not exists idx_variations_exercise_id on variations (exercise_id);
create index if not exists idx_exercises_default_variation_id on exercises (default_variation_id);

-- folders / plan entries. plan_entries.user_id is already covered by the
-- unique (user_id, date) constraint from 0002.
create index if not exists idx_folders_user_id on folders (user_id);
create index if not exists idx_folders_parent_folder_id on folders (parent_folder_id);
create index if not exists idx_plan_entries_workout_id on plan_entries (workout_id);
create index if not exists idx_plan_entries_session_id on plan_entries (session_id);

-- ── Part 2: (select auth.uid()) for the policies 0016 didn't touch ──────────
-- Same USING/WITH CHECK semantics as 0002/0003, only the auth.uid() call form
-- changes. DROP + CREATE on an RLS-enabled table is safe: no policy = deny,
-- so RLS never opens up between the statements.

drop policy if exists "own_workout_exercises" on workout_exercises;
create policy "own_workout_exercises" on workout_exercises
  for all
  using (
    exists (
      select 1 from workouts w join programs p on p.id = w.program_id
      where w.id = workout_id and p.user_id = (select auth.uid()))
  )
  with check (
    exists (
      select 1 from workouts w join programs p on p.id = w.program_id
      where w.id = workout_id and p.user_id = (select auth.uid()))
  );

drop policy if exists "own_set_specs" on set_specs;
create policy "own_set_specs" on set_specs
  for all
  using (
    exists (
      select 1 from workout_exercises we
        join workouts w on w.id = we.workout_id
        join programs p on p.id = w.program_id
      where we.id = workout_exercise_id and p.user_id = (select auth.uid()))
  )
  with check (
    exists (
      select 1 from workout_exercises we
        join workouts w on w.id = we.workout_id
        join programs p on p.id = w.program_id
      where we.id = workout_exercise_id and p.user_id = (select auth.uid()))
  );

drop policy if exists "own_session_sets" on session_sets;
create policy "own_session_sets" on session_sets
  for all
  using (
    exists (select 1 from sessions s
            where s.id = session_id and s.user_id = (select auth.uid()))
  )
  with check (
    exists (select 1 from sessions s
            where s.id = session_id and s.user_id = (select auth.uid()))
  );

drop policy if exists "own_settings" on user_settings;
create policy "own_settings" on user_settings
  for all
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
