-- ci-rls-smoke.sql (BAK-226): cross-user RLS smoke test for the local Supabase
-- stack. Run as the postgres superuser (scripts/ci-rls-smoke.sh does this):
-- fixtures are inserted RLS-free, then the script impersonates each fake
-- authenticated user with SET LOCAL ROLE + request.jwt.claims (what auth.uid()
-- reads) and asserts user A can neither read nor write user B's rows in
-- sessions, workouts, and folders. Everything runs in one transaction that is
-- rolled back at the end, so the database is left exactly as found.

begin;

-- The CLI's local stack doesn't carry hosted Supabase's table GRANTs to the
-- authenticated role for migration-created tables, and this script tests RLS
-- policies, not grants. Grant inside the transaction (rolled back with it) so
-- SET LOCAL ROLE authenticated can reach the tables and RLS does the isolating.
grant usage on schema public to authenticated;
grant all on all tables in schema public to authenticated;

-- ── Fixtures (as postgres: bypasses RLS) ─────────────────────────────────────
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('aaaaaaaa-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'rls-smoke-a@example.test', '', now(), now()),
  ('bbbbbbbb-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'rls-smoke-b@example.test', '', now(), now());

insert into folders (id, user_id, name, color_token) values
  ('aaaaaaaa-0000-0000-0000-00000000000f', 'aaaaaaaa-0000-0000-0000-000000000001', 'A folder', 'blue'),
  ('bbbbbbbb-0000-0000-0000-00000000000f', 'bbbbbbbb-0000-0000-0000-000000000001', 'B folder', 'teal');

insert into programs (id, user_id, name, weeks) values
  ('aaaaaaaa-0000-0000-0000-0000000000a0', 'aaaaaaaa-0000-0000-0000-000000000001', 'A program', 4),
  ('bbbbbbbb-0000-0000-0000-0000000000a0', 'bbbbbbbb-0000-0000-0000-000000000001', 'B program', 4);

insert into workouts (id, program_id, name, "order") values
  ('aaaaaaaa-0000-0000-0000-0000000000b0', 'aaaaaaaa-0000-0000-0000-0000000000a0', 'A workout', 0),
  ('bbbbbbbb-0000-0000-0000-0000000000b0', 'bbbbbbbb-0000-0000-0000-0000000000a0', 'B workout', 0);

insert into sessions (id, user_id, workout_id, workout_name) values
  ('aaaaaaaa-0000-0000-0000-0000000000c0', 'aaaaaaaa-0000-0000-0000-000000000001',
   'aaaaaaaa-0000-0000-0000-0000000000b0', 'A workout'),
  ('bbbbbbbb-0000-0000-0000-0000000000c0', 'bbbbbbbb-0000-0000-0000-000000000001',
   'bbbbbbbb-0000-0000-0000-0000000000b0', 'B workout');

-- ── Become user A ────────────────────────────────────────────────────────────
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

-- A must see exactly their own rows and none of B's.
do $$
begin
  if (select count(*) from sessions) <> 1
     or exists (select 1 from sessions where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s sessions';
  end if;
  if (select count(*) from workouts) <> 1
     or exists (select 1 from workouts where id = 'bbbbbbbb-0000-0000-0000-0000000000b0') then
    raise exception 'RLS leak: user A can read user B''s workouts';
  end if;
  if (select count(*) from folders) <> 1
     or exists (select 1 from folders where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s folders';
  end if;
end $$;

-- A must not be able to insert rows into B's data. Each attempt must be
-- rejected by RLS (SQLSTATE 42501, insufficient_privilege); if the insert
-- succeeds instead, the outer RAISE fails the script.
do $$
begin
  begin
    insert into sessions (user_id, workout_name)
      values ('bbbbbbbb-0000-0000-0000-000000000001', 'smuggled');
    raise exception 'RLS hole: user A inserted a session owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;

  begin
    insert into workouts (program_id, name, "order")
      values ('bbbbbbbb-0000-0000-0000-0000000000a0', 'smuggled', 99);
    raise exception 'RLS hole: user A inserted a workout into user B''s program';
  exception when insufficient_privilege then null; -- expected
  end;

  begin
    insert into folders (user_id, name, color_token)
      values ('bbbbbbbb-0000-0000-0000-000000000001', 'smuggled', 'pink');
    raise exception 'RLS hole: user A inserted a folder owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;
end $$;

-- ── Become user B: symmetric read check ──────────────────────────────────────
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

do $$
begin
  if (select count(*) from sessions) <> 1
     or exists (select 1 from sessions where user_id = 'aaaaaaaa-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user B can read user A''s sessions';
  end if;
  if (select count(*) from workouts) <> 1
     or exists (select 1 from workouts where id = 'aaaaaaaa-0000-0000-0000-0000000000b0') then
    raise exception 'RLS leak: user B can read user A''s workouts';
  end if;
  if (select count(*) from folders) <> 1
     or exists (select 1 from folders where user_id = 'aaaaaaaa-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user B can read user A''s folders';
  end if;
end $$;

-- ── Custom exercises & variations (0022) ─────────────────────────────────────
-- Fixtures must be inserted as postgres (RLS-free), so drop back to superuser.
reset role;

-- 0022 mints the id of every user-owned catalog row in a BEFORE INSERT trigger,
-- so these fixtures cannot pick their own ids the way the ones above do.
-- Capture what the server assigned and hand it to the later blocks through
-- transaction-local settings (rolled back with everything else, and readable
-- from any role, unlike a temp table).
--
-- `curated_exercise` is one curated exercise that already has curated
-- variations: several assertions below need both users to look at the same one.
do $$
declare
  a_ex uuid; b_ex uuid; a_var uuid; b_var uuid;
  curated_ex uuid; curated_variations int;
begin
  insert into exercises (user_id, name, muscle_group)
    values ('aaaaaaaa-0000-0000-0000-000000000001', 'A custom lift', 'Chest')
    returning id into a_ex;
  insert into exercises (user_id, name, muscle_group)
    values ('bbbbbbbb-0000-0000-0000-000000000001', 'B custom lift', 'Chest')
    returning id into b_ex;

  insert into variations (exercise_id, user_id, name)
    values (a_ex, 'aaaaaaaa-0000-0000-0000-000000000001', 'A custom variation')
    returning id into a_var;
  insert into variations (exercise_id, user_id, name)
    values (b_ex, 'bbbbbbbb-0000-0000-0000-000000000001', 'B custom variation')
    returning id into b_var;

  insert into exercise_notes (user_id, exercise_id, text)
    values ('bbbbbbbb-0000-0000-0000-000000000001', b_ex, 'B private note');

  select e.id into strict curated_ex
    from exercises e
    where e.user_id is null
      and exists (select 1 from variations v
                  where v.exercise_id = e.id and v.user_id is null)
    order by e.name, e.id
    limit 1;
  select count(*) into curated_variations
    from variations where exercise_id = curated_ex and user_id is null;

  perform set_config('smoke.a_exercise', a_ex::text, true);
  perform set_config('smoke.b_exercise', b_ex::text, true);
  perform set_config('smoke.a_variation', a_var::text, true);
  perform set_config('smoke.b_variation', b_var::text, true);
  perform set_config('smoke.curated_exercise', curated_ex::text, true);
  perform set_config('smoke.curated_variations', curated_variations::text, true);
end $$;

-- Become user A again.
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

do $$
declare
  a_ex uuid := current_setting('smoke.a_exercise')::uuid;
  a_var uuid := current_setting('smoke.a_variation')::uuid;
begin
  -- A sees curated rows + their own, never B's.
  if exists (select 1 from exercises where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s custom exercises';
  end if;
  if not exists (select 1 from exercises where id = a_ex) then
    raise exception 'RLS regression: user A cannot read their own custom exercise';
  end if;
  if not exists (select 1 from exercises where user_id is null) then
    raise exception 'RLS regression: curated catalog is no longer readable';
  end if;
  if exists (select 1 from variations where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s custom variations';
  end if;
  if not exists (select 1 from variations where id = a_var) then
    raise exception 'RLS regression: user A cannot read their own custom variation';
  end if;
  if not exists (select 1 from variations where user_id is null) then
    raise exception 'RLS regression: curated variation catalog is no longer readable';
  end if;
  if exists (select 1 from exercise_notes where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') then
    raise exception 'RLS leak: user A can read user B''s exercise notes';
  end if;
end $$;

do $$
declare
  curated_id uuid := current_setting('smoke.curated_exercise')::uuid;
  a_ex uuid := current_setting('smoke.a_exercise')::uuid;
  b_ex uuid := current_setting('smoke.b_exercise')::uuid;
  b_var uuid := current_setting('smoke.b_variation')::uuid;
begin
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

  begin
    update exercises set archived_at = now() where id = curated_id;
    if found then
      raise exception 'RLS hole: user A archived a curated exercise';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A must not edit B's custom exercise.
  begin
    update exercises set archived_at = now() where id = b_ex;
    if found then
      raise exception 'RLS hole: user A archived user B''s custom exercise';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A must not claim curated exercises as their own. This isolates a
  -- USING-only hole (e.g. `using (true) with check (user_id = ...)`) that the
  -- name/archived_at cases above cannot: those are also blocked by WITH CHECK,
  -- but reassigning user_id on an unowned row is filtered only by USING.
  begin
    update exercises set user_id = 'aaaaaaaa-0000-0000-0000-000000000001'
      where user_id is null;
    if found then
      raise exception 'RLS hole: user A claimed curated exercises';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A must not claim curated variations as their own (mirrors the exercises
  -- ownership-hijack case above; update_own_variations has the identical
  -- USING/WITH-CHECK shape and is exposed to the same using(true) bug class).
  begin
    update variations set user_id = 'aaaaaaaa-0000-0000-0000-000000000001'
      where user_id is null;
    if found then
      raise exception 'RLS hole: user A claimed curated variations';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A must not update or delete B's custom variation.
  begin
    update variations set name = 'defaced' where id = b_var;
    if found then
      raise exception 'RLS hole: user A updated user B''s custom variation';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  begin
    delete from variations where id = b_var;
    if found then
      raise exception 'RLS hole: user A deleted user B''s custom variation';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A must not delete B's exercise note.
  begin
    delete from exercise_notes where user_id = 'bbbbbbbb-0000-0000-0000-000000000001';
    if found then
      raise exception 'RLS hole: user A deleted user B''s exercise note';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  -- A MAY attach their own variation to a curated exercise: the whole point.
  insert into variations (exercise_id, user_id, name)
    values (curated_id, 'aaaaaaaa-0000-0000-0000-000000000001', 'A on curated');

  -- A must not attach a variation owned by B, even to their own exercise.
  begin
    insert into variations (exercise_id, user_id, name)
      values (a_ex, 'bbbbbbbb-0000-0000-0000-000000000001', 'smuggled');
    raise exception 'RLS hole: user A inserted a variation owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;

  -- A must not attach a variation to B's exercise (invisible parent).
  begin
    insert into variations (exercise_id, user_id, name)
      values (b_ex, 'aaaaaaaa-0000-0000-0000-000000000001', 'smuggled');
    raise exception 'RLS hole: user A attached a variation to user B''s exercise';
  exception when insufficient_privilege then null; -- expected
  end;

  -- A MAY note a curated exercise; A must not write a note as B.
  insert into exercise_notes (user_id, exercise_id, text)
    values ('aaaaaaaa-0000-0000-0000-000000000001', curated_id, 'A private note');

  -- INSERT only consults WITH CHECK, so read the note back to also exercise
  -- USING on the `for all` own_exercise_notes policy (e.g. `using (false)`
  -- would pass the insert above but must not pass this).
  if not exists (
    select 1 from exercise_notes
    where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' and exercise_id = curated_id
  ) then
    raise exception 'RLS regression: user A cannot read back their own exercise note';
  end if;

  begin
    insert into exercise_notes (user_id, exercise_id, text)
      values ('bbbbbbbb-0000-0000-0000-000000000001', curated_id, 'smuggled');
    raise exception 'RLS hole: user A wrote an exercise note owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;
end $$;

-- ── The id a user-owned row lands at is the server's choice, not the caller's ─
-- The curated id space is publicly derivable (uuid5 of the exercise name), so a
-- client that can place a row at an id of its choosing can squat a *future*
-- curated id: the later `on conflict (id) do nothing` seed silently skips it and
-- its variations attach to the squatter's private row. Every attack insert above
-- lets Postgres default the id, so none of them can see this.
do $$
declare
  chosen_exercise  uuid := 'c0ffee00-0000-4000-8000-000000000001';
  chosen_variation uuid := 'c0ffee00-0000-4000-8000-000000000002';
  landed_exercise  uuid;
  landed_variation uuid;
begin
  insert into exercises (id, user_id, name, muscle_group)
    values (chosen_exercise, 'aaaaaaaa-0000-0000-0000-000000000001',
            'A squatted exercise', 'Chest')
    returning id into landed_exercise;

  if landed_exercise = chosen_exercise then
    raise exception 'id squatting: user A placed an exercise at an id of their choosing';
  end if;
  if exists (select 1 from exercises where id = chosen_exercise) then
    raise exception 'id squatting: the caller-chosen exercise id is now occupied';
  end if;
  if not exists (select 1 from exercises
                 where id = landed_exercise and name = 'A squatted exercise') then
    raise exception 'RLS regression: user A cannot read back the exercise they created';
  end if;

  insert into variations (id, exercise_id, user_id, name)
    values (chosen_variation, landed_exercise,
            'aaaaaaaa-0000-0000-0000-000000000001', 'A squatted variation')
    returning id into landed_variation;

  if landed_variation = chosen_variation then
    raise exception 'id squatting: user A placed a variation at an id of their choosing';
  end if;
  if exists (select 1 from variations where id = chosen_variation) then
    raise exception 'id squatting: the caller-chosen variation id is now occupied';
  end if;

  -- ...and the mint must not fire on a row the caller already owns. PostgREST
  -- upserts as `insert ... on conflict (id) do update`, and a BEFORE INSERT
  -- trigger runs before conflict arbitration: an unconditional mint would make
  -- every edit arbitrate against a fresh id, never conflict, and fork the row.
  insert into exercises (id, user_id, name, muscle_group)
    values (landed_exercise, 'aaaaaaaa-0000-0000-0000-000000000001',
            'A squatted exercise (renamed)', 'Chest')
    on conflict (id) do update set name = excluded.name;
  if (select count(*) from exercises
      where user_id = 'aaaaaaaa-0000-0000-0000-000000000001'
        and name like 'A squatted exercise%') <> 1 then
    raise exception 'regression: upserting an owned exercise inserted a second row';
  end if;

  insert into variations (id, exercise_id, user_id, name)
    values (landed_variation, landed_exercise,
            'aaaaaaaa-0000-0000-0000-000000000001', 'A squatted variation (renamed)')
    on conflict (id) do update set name = excluded.name;
  if (select count(*) from variations
      where exercise_id = landed_exercise and name like 'A squatted variation%') <> 1 then
    raise exception 'regression: upserting an owned variation inserted a second row';
  end if;
end $$;

-- ── The two UPDATE WITH CHECK `exists` clauses ───────────────────────────────
-- Neither `update_own_variations` nor `own_exercise_notes` is pinned by the
-- assertions above: deleting the visible-parent clause from either one leaves
-- every one of them passing. Re-parenting an owned row is what isolates them.
do $$
declare
  a_var uuid := current_setting('smoke.a_variation')::uuid;
  b_ex  uuid := current_setting('smoke.b_exercise')::uuid;
  curated_id uuid := current_setting('smoke.curated_exercise')::uuid;
begin
  begin
    update variations set exercise_id = b_ex where id = a_var;
    raise exception 'RLS hole: user A re-parented their variation onto user B''s exercise';
  exception when insufficient_privilege then null; -- expected
  end;

  begin
    update exercise_notes set exercise_id = b_ex
      where user_id = 'aaaaaaaa-0000-0000-0000-000000000001'
        and exercise_id = curated_id;
    raise exception 'RLS hole: user A re-parented their note onto user B''s exercise';
  exception when insufficient_privilege then null; -- expected
  end;
end $$;

-- ── exercise_id / variation_id ownership on workout_exercises + session_sets ─
-- Both columns were uncheckable-by-construction while the catalog was global.
-- Now they are cross-tenant: an unchecked reference to another user's private
-- exercise is invisible to them and blocks their delete (NO ACTION FK) forever.
do $$
declare
  a_workout uuid := 'aaaaaaaa-0000-0000-0000-0000000000b0';
  a_session uuid := 'aaaaaaaa-0000-0000-0000-0000000000c0';
  a_ex uuid := current_setting('smoke.a_exercise')::uuid;
  b_ex uuid := current_setting('smoke.b_exercise')::uuid;
  b_var uuid := current_setting('smoke.b_variation')::uuid;
  curated_id uuid := current_setting('smoke.curated_exercise')::uuid;
begin
  -- The legitimate writes must keep working: curated and own, with and without
  -- a variation. Without these the check above passes trivially if the new
  -- clause is too strict.
  insert into workout_exercises (workout_id, exercise_id, "order")
    values (a_workout, curated_id, 90);
  insert into workout_exercises (workout_id, exercise_id, "order")
    values (a_workout, a_ex, 91);
  insert into session_sets (session_id, exercise_id, reps, weight, type, "order")
    values (a_session, curated_id, 5, 60, 'working', 90);

  begin
    insert into workout_exercises (workout_id, exercise_id, "order")
      values (a_workout, b_ex, 92);
    raise exception 'RLS hole: user A referenced user B''s private exercise from their workout';
  exception when insufficient_privilege then null; -- expected
  end;

  begin
    insert into workout_exercises (workout_id, exercise_id, variation_id, "order")
      values (a_workout, curated_id, b_var, 93);
    raise exception 'RLS hole: user A referenced user B''s private variation from their workout';
  exception when insufficient_privilege then null; -- expected
  end;

  begin
    insert into session_sets (session_id, exercise_id, reps, weight, type, "order")
      values (a_session, b_ex, 5, 60, 'working', 91);
    raise exception 'RLS hole: user A logged a set against user B''s private exercise';
  exception when insufficient_privilege then null; -- expected
  end;

  begin
    insert into session_sets (session_id, exercise_id, variation_id, reps, weight, type, "order")
      values (a_session, curated_id, b_var, 5, 60, 'working', 92);
    raise exception 'RLS hole: user A logged a set against user B''s private variation';
  exception when insufficient_privilege then null; -- expected
  end;

  -- The own-exercise positive control leaves a NO ACTION FK on a_ex, which the
  -- cascade check below has to be able to delete. Drop it now that it has
  -- proved the new WITH CHECK clause admits an owned exercise.
  delete from workout_exercises where workout_id = a_workout and exercise_id = a_ex;
end $$;

-- ── A private child under a CURATED parent (the headline feature) ────────────
-- Attaching your own variation / note to a curated exercise is the whole point
-- of 0022, and it is also its only shared-parent leak path: two users' private
-- rows now hang off one row everybody can read.
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

do $$
declare
  curated_id uuid := current_setting('smoke.curated_exercise')::uuid;
  curated_variations int := current_setting('smoke.curated_variations')::int;
begin
  insert into variations (exercise_id, user_id, name)
    values (curated_id, 'bbbbbbbb-0000-0000-0000-000000000001', 'B private on curated');
  insert into exercise_notes (user_id, exercise_id, text)
    values ('bbbbbbbb-0000-0000-0000-000000000001', curated_id, 'B private note on curated');

  if not exists (select 1 from variations
                 where exercise_id = curated_id and name = 'B private on curated') then
    raise exception 'RLS regression: user B cannot read back their variation on a curated exercise';
  end if;
  if exists (select 1 from variations where name = 'A on curated') then
    raise exception 'RLS leak: user B can see user A''s private variation on a curated exercise';
  end if;
  if exists (select 1 from exercise_notes where text = 'A private note') then
    raise exception 'RLS leak: user B can see user A''s private note on a curated exercise';
  end if;
  if (select count(*) from variations
      where exercise_id = curated_id and user_id is null) <> curated_variations then
    raise exception 'RLS regression: user B lost sight of the curated variations';
  end if;
end $$;

do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

do $$
declare
  curated_id uuid := current_setting('smoke.curated_exercise')::uuid;
  curated_variations int := current_setting('smoke.curated_variations')::int;
begin
  if exists (select 1 from variations where name = 'B private on curated') then
    raise exception 'RLS leak: user A can see user B''s private variation on a curated exercise';
  end if;
  if exists (select 1 from exercise_notes where text = 'B private note on curated') then
    raise exception 'RLS leak: user A can see user B''s private note on a curated exercise';
  end if;
  if not exists (select 1 from variations
                 where exercise_id = curated_id and name = 'A on curated') then
    raise exception 'RLS regression: user A lost their own variation on a curated exercise';
  end if;
  if (select count(*) from variations
      where exercise_id = curated_id and user_id is null) <> curated_variations then
    raise exception 'RLS regression: user A lost sight of the curated variations';
  end if;
end $$;

-- ── The cascade (last: it destroys fixtures) ─────────────────────────────────
-- `variations.exercise_id` is ON DELETE CASCADE and the cascade runs as table
-- owner, bypassing RLS. Deleting an exercise you own must therefore take your
-- own variations and nothing else — this is the payload half of the id-squatting
-- chain, and the assertion that survives even if the mint above is ever removed.
do $$
declare
  a_ex uuid := current_setting('smoke.a_exercise')::uuid;
  a_var uuid := current_setting('smoke.a_variation')::uuid;
  curated_before bigint;
begin
  select count(*) into curated_before from variations where user_id is null;

  delete from exercises where id = a_ex;
  if exists (select 1 from exercises where id = a_ex) then
    raise exception 'regression: user A could not delete their own exercise';
  end if;
  if exists (select 1 from variations where id = a_var) then
    raise exception 'regression: deleting an owned exercise left its variation behind';
  end if;
  if (select count(*) from variations where user_id is null) <> curated_before then
    raise exception 'cascade leak: deleting an owned exercise destroyed curated variations';
  end if;
end $$;

rollback;

\echo ok: RLS smoke checks passed (all fixtures rolled back)
