-- BAK-223: WITH CHECK must validate that cross-table references point at rows
-- owned by the same user.
--
-- FK existence checks (and ON DELETE CASCADE / SET NULL actions) run as table
-- owner and bypass RLS, so a second authenticated user could set e.g.
-- workouts.folder_id to another user's folder UUID; when that user later
-- deletes their folder, the cascade destroys the attacker's-choice rows too —
-- cross-tenant data destruction through a column with no ownership check.
--
-- This migration recreates the five affected policies:
--   - USING clauses keep their existing semantics (from 0001/0002/0007),
--     rewritten to `(select auth.uid())` so Postgres evaluates it once per
--     statement instead of per row (the remaining policies get the same
--     rewrite in 0017 / BAK-224).
--   - WITH CHECK additionally validates every referencing column. The
--     ownership subqueries themselves run under the current user's RLS, which
--     is exactly the check we want: you can only reference rows you can see.
--
-- DROP POLICY + CREATE POLICY on an RLS-enabled table is safe to run live:
-- RLS stays enabled throughout, and a table with RLS enabled and no policy
-- simply denies access for the instant between the two statements.
-- (Applying to the live project is a manual, human-gated step.)

-- ── programs: user ownership + folder_id must be the user's own folder ──────
drop policy if exists "own_programs" on programs;
create policy "own_programs" on programs
  for all
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and (folder_id is null or exists (
      select 1 from folders f
      where f.id = folder_id and f.user_id = (select auth.uid())))
  );

-- ── workouts: program ownership + folder_id ownership ───────────────────────
drop policy if exists "own_workouts" on workouts;
create policy "own_workouts" on workouts
  for all
  using (
    exists (select 1 from programs p
            where p.id = program_id and p.user_id = (select auth.uid()))
  )
  with check (
    exists (select 1 from programs p
            where p.id = program_id and p.user_id = (select auth.uid()))
    and (folder_id is null or exists (
      select 1 from folders f
      where f.id = folder_id and f.user_id = (select auth.uid())))
  );

-- ── sessions: user ownership + workout_id must be the user's own workout ────
-- workout_id is nullable since 0015 (history outlives templates).
drop policy if exists "own_sessions" on sessions;
create policy "own_sessions" on sessions
  for all
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and (workout_id is null or exists (
      select 1 from workouts w
        join programs p on p.id = w.program_id
      where w.id = workout_id and p.user_id = (select auth.uid())))
  );

-- ── plan_entries: user ownership + workout_id / session_id ownership ─────────
drop policy if exists "own_plan_entries" on plan_entries;
create policy "own_plan_entries" on plan_entries
  for all
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and (workout_id is null or exists (
      select 1 from workouts w
        join programs p on p.id = w.program_id
      where w.id = workout_id and p.user_id = (select auth.uid())))
    and (session_id is null or exists (
      select 1 from sessions s
      where s.id = session_id and s.user_id = (select auth.uid())))
  );

-- ── folders: user ownership + parent_folder_id ownership ─────────────────────
-- Same vector as folder_id above: parenting your folder under another user's
-- folder would let their delete cascade into your subtree.
--
-- A folders policy can't subquery folders directly — Postgres rejects
-- self-referential policies at query time ("infinite recursion detected in
-- policy"). The parent-ownership check therefore lives in a SECURITY DEFINER
-- helper, which reads folders as the function owner (no RLS, no recursion).
-- It leaks nothing: it only answers "does this folder id belong to this user".
create or replace function public.folder_belongs_to(folder_id uuid, owner uuid)
returns boolean
language sql
security definer
set search_path = ''
stable
as $$
  select exists (
    select 1 from public.folders f
    where f.id = folder_id and f.user_id = owner);
$$;

revoke all on function public.folder_belongs_to(uuid, uuid) from public;
grant execute on function public.folder_belongs_to(uuid, uuid) to authenticated;

drop policy if exists "own_folders" on folders;
create policy "own_folders" on folders
  for all
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and (parent_folder_id is null
         or public.folder_belongs_to(parent_folder_id, (select auth.uid())))
  );
