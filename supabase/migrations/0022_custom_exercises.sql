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

-- ── 4b. The server, not the client, picks the id of a user-owned row ────────
-- Before this migration neither table had an INSERT policy, so no client could
-- place a row at a primary key of its choosing. The policies above constrain
-- `user_id` but say nothing about `id`, and the client sends `id` explicitly —
-- which re-opens exactly that door, and the curated id space is publicly
-- derivable (`uuid5(OID_NAMESPACE, 'pulse:exercise:<name>')`, see 0005).
--
-- The attack: squat a plausible *future* curated id. Every catalog seed in this
-- repo is `on conflict (id) do nothing`, so the later curated migration silently
-- skips the squatted row; its variations then attach to the attacker's private
-- exercise, and because `variations.exercise_id` is ON DELETE CASCADE and the
-- owner may delete their own exercise — with the cascade running as table owner,
-- bypassing RLS — curated rows are destroyed for every user. The shorter variant
-- needs no exercise at all: plant a variation at a future curated variation id
-- under a curated parent and that curated variation can never be seeded.
--
-- So a user-owned row gets a server-generated id, which is what the spec
-- specified in the first place. Two details matter:
--
--   * The mint is skipped when the supplied id already identifies a row owned by
--     the same user. PostgREST upserts as `insert ... on conflict (id) do
--     update`, and a BEFORE INSERT trigger fires *before* conflict arbitration —
--     an unconditional `new.id := gen_random_uuid()` would therefore make every
--     upsert arbitrate against a brand-new id, never conflict, and insert a
--     duplicate row instead of updating. Editing a custom exercise would fork it.
--   * Curated rows (`user_id is null`) are untouched, so the seed migrations and
--     any future hand-applied catalog SQL keep their deterministic ids.
--
-- SECURITY INVOKER (the default): the ownership probe runs under the caller's
-- RLS, so "a row owned by the same user" means one they can actually see. A row
-- someone else owns is invisible, the id is minted, and the insert is then
-- rejected by `insert_own_*` anyway.
create or replace function public.exercises_server_generated_id()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.user_id is not null
     and not exists (select 1 from public.exercises e
                     where e.id = new.id and e.user_id = new.user_id) then
    new.id := gen_random_uuid();
  end if;
  return new;
end;
$$;

drop trigger if exists exercises_server_generated_id on exercises;
create trigger exercises_server_generated_id
  before insert on exercises
  for each row execute function public.exercises_server_generated_id();

create or replace function public.variations_server_generated_id()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.user_id is not null
     and not exists (select 1 from public.variations v
                     where v.id = new.id and v.user_id = new.user_id) then
    new.id := gen_random_uuid();
  end if;
  return new;
end;
$$;

drop trigger if exists variations_server_generated_id on variations;
create trigger variations_server_generated_id
  before insert on variations
  for each row execute function public.variations_server_generated_id();

-- ── 4c. …and it stays there: `id` is immutable on a user-owned row ───────────
-- The two triggers above are BEFORE INSERT only, which closes just half the
-- door. `update_own_exercises` / `update_own_variations` constrain `user_id`,
-- not `id`, so without the triggers below
--
--   update exercises set id = '<derivable future curated id>' where id = '<mine>';
--
-- passes RLS and *relocates* an owned row onto a squatted id — reinstating the
-- whole chain described in 4b (silently skipped seed → curated variations
-- attached to a private parent → destroyed for everyone by the owner's delete
-- cascade). Any id the client can reach by UPDATE is an id it can choose.
--
-- Raising rather than silently reverting to `old.id`: a client that sends a
-- changed id has a bug, and a bug that surfaces as a 403 is one someone fixes.
-- Silently keeping the old value would make the write look like it worked.
-- `insufficient_privilege` (42501) is the same SQLSTATE RLS itself uses, so
-- PostgREST answers 403 exactly as it does for a policy rejection.
--
-- A no-op `set id = <the row's own id>` is allowed: PostgREST PATCHes send every
-- column of the write row, so an ordinary edit re-states the row's own id.
--
-- Curated rows (`old.user_id is null`) are exempt — migrations legitimately
-- manage those, and RLS already keeps authenticated users out of them entirely.
-- `user_id` needs no trigger of its own: `update_own_*` carries USING **and**
-- WITH CHECK on `(select auth.uid()) = user_id`, so the new row must still be
-- owned by the caller — disowning to `null` or handing over to another user both
-- fail WITH CHECK, and a curated row is not even visible to UPDATE via USING.
-- Verified in scripts/ci-rls-smoke.sql rather than assumed.
create or replace function public.exercises_immutable_id()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.user_id is not null and new.id is distinct from old.id then
    raise exception 'the id of a user-owned exercise cannot be changed'
      using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

drop trigger if exists exercises_immutable_id on exercises;
create trigger exercises_immutable_id
  before update on exercises
  for each row execute function public.exercises_immutable_id();

create or replace function public.variations_immutable_id()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.user_id is not null and new.id is distinct from old.id then
    raise exception 'the id of a user-owned variation cannot be changed'
      using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

drop trigger if exists variations_immutable_id on variations;
create trigger variations_immutable_id
  before update on variations
  for each row execute function public.variations_immutable_id();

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

-- ── 6. exercise_id / variation_id become cross-tenant columns ───────────────
-- `own_workout_exercises` (0017) and `own_session_sets` (0002/0017) validate
-- only the parent workout / session. That was complete while the catalog was
-- global — every exercise_id was a row everybody could see. This migration ends
-- that: a private exercise now belongs to exactly one user, so those columns
-- join the list 0016 was written for.
--
-- Unchecked, a user can point their own workout row (or a logged set) at another
-- user's private exercise. Both FKs are NO ACTION, and FK checks run as table
-- owner and bypass RLS, so the reference is invisible to the victim and
-- permanently blocks the delete of their exercise — and, through the
-- `on delete cascade` from auth.users, of their account.
--
-- USING keeps the existing parent-ownership semantics verbatim; WITH CHECK gains
-- the 0016 reference-ownership clauses ("you may only reference a row you can
-- see"). No `to` clause, matching the policies being replaced.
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
    and exists (
      select 1 from exercises e
      where e.id = exercise_id
        and (e.user_id is null or e.user_id = (select auth.uid())))
    and (variation_id is null or exists (
      select 1 from variations v
      where v.id = variation_id
        and (v.user_id is null or v.user_id = (select auth.uid()))))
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
    and exists (
      select 1 from exercises e
      where e.id = exercise_id
        and (e.user_id is null or e.user_id = (select auth.uid())))
    and (variation_id is null or exists (
      select 1 from variations v
      where v.id = variation_id
        and (v.user_id is null or v.user_id = (select auth.uid()))))
  );
