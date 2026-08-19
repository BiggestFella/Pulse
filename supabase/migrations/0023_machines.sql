-- BAK-311 — machine tagging: distinguish which physical machine an exercise was
-- logged on. The same movement (same exercise + variation) can be performed on
-- different physical machines whose weight stacks aren't calibrated alike, so a
-- log of "50kg" is only comparable within one machine. Users define machines
-- per exercise and tag logged sets with one; the variation model is untouched
-- (machine identity is an orthogonal attribute, per the ticket).
--
-- Machines are ALWAYS user-owned — there are no curated machine rows and never
-- will be (a machine is one gym's physical apparatus), so unlike exercises /
-- variations (0022) there is no derivable-id space to squat and no curated/owned
-- split to police: the 0022 server-generated-id and immutable-id triggers are
-- deliberately not replicated here. A cross-user id collision on upsert fails
-- loudly instead (the conflicting row is invisible under RLS, so
-- `on conflict do update` raises rather than hijacks).

-- ── 1. machines ──────────────────────────────────────────────────────────────
-- Archive, never delete: session_sets.machine_id references these rows and
-- history must keep rendering its machine label after the machine is retired
-- (same stance as exercises/variations archiving in 0022).
create table machines (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  exercise_id uuid not null references exercises(id),
  name text not null,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  constraint machines_name_not_blank check (length(btrim(name)) > 0)
);

alter table machines enable row level security;

-- Strictly private (no curated tier): visible and writable only to the owner.
-- WITH CHECK also validates the exercise reference per the 0016/0022
-- reference-ownership rule — FK checks run as table owner and bypass RLS, so
-- without this a user could pin their machine to another user's private
-- exercise and (via the NO ACTION FK) block that exercise's delete forever.
create policy "own_machines" on machines
  for all
  to authenticated
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and exists (
      select 1 from exercises e
      where e.id = exercise_id
        and (e.user_id is null or e.user_id = (select auth.uid())))
  );

create index if not exists idx_machines_exercise_id on machines (exercise_id);
create index if not exists idx_machines_user_id on machines (user_id);

-- ── 2. session_sets.machine_id ───────────────────────────────────────────────
-- Nullable: untagged sets (every pre-0023 row, watch-logged sets, exercises
-- with no machines defined) stay meaningful. NO ACTION FK + archive-only UI
-- keeps historical tags resolvable.
alter table session_sets add column if not exists machine_id uuid references machines(id);

create index if not exists idx_session_sets_machine_id on session_sets (machine_id);

-- ── 3. machine_id joins the cross-tenant columns of own_session_sets ─────────
-- Same reasoning as 0022 §6: unchecked, a logged set could reference another
-- user's machine row. USING and the existing WITH CHECK clauses are verbatim
-- from 0022; only the machine clause is new. No `to` clause, matching the
-- policy being replaced.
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
    and exists (
      select 1 from exercises e
      where e.id = exercise_id
        and (e.user_id is null or e.user_id = (select auth.uid())))
    and (variation_id is null or exists (
      select 1 from variations v
      where v.id = variation_id
        and (v.user_id is null or v.user_id = (select auth.uid()))))
    and (machine_id is null or exists (
      select 1 from machines m
      where m.id = machine_id and m.user_id = (select auth.uid())))
  );
