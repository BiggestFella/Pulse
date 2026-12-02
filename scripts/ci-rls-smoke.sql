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

-- ── …and it cannot be RELOCATED there by UPDATE either ───────────────────────
-- The mint above is BEFORE INSERT. `update_own_exercises` / `update_own_variations`
-- constrain `user_id`, not `id`, so an owned row could otherwise be moved onto a
-- chosen id by UPDATE and the squat would be back. Deleting either
-- `*_immutable_id` trigger from 0022 makes both attack UPDATEs succeed, so the
-- inner RAISE fires and this block fails.
--
-- The rows used here are deliberately childless: `variations.exercise_id` and
-- 0019's composite `exercises(default_variation_id, id)` FK are both ON UPDATE
-- NO ACTION, so re-iding a row that *has* children would be refused by the FK
-- and the assertion would prove nothing about the trigger.
do $$
declare
  a_user uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  chosen_exercise  uuid := 'c0ffee00-0000-4000-8000-000000000003';
  chosen_variation uuid := 'c0ffee00-0000-4000-8000-000000000004';
  curated_id uuid := current_setting('smoke.curated_exercise')::uuid;
  bare_exercise uuid;
  variation_parent uuid;
  bare_variation uuid;
begin
  insert into exercises (user_id, name, muscle_group)
    values (a_user, 'A relocatable lift', 'Back') returning id into bare_exercise;
  insert into exercises (user_id, name, muscle_group)
    values (a_user, 'A relocatable parent', 'Back') returning id into variation_parent;
  insert into variations (exercise_id, user_id, name)
    values (variation_parent, a_user, 'A relocatable variation')
    returning id into bare_variation;

  begin
    update exercises set id = chosen_exercise where id = bare_exercise;
    raise exception 'id squatting: user A relocated their exercise onto an id of their choosing';
  exception when insufficient_privilege then null; -- expected
  end;
  if not exists (select 1 from exercises where id = bare_exercise) then
    raise exception 'id squatting: the refused relocation moved the exercise anyway';
  end if;
  if exists (select 1 from exercises where id = chosen_exercise) then
    raise exception 'id squatting: an UPDATE occupied the caller-chosen exercise id';
  end if;

  begin
    update variations set id = chosen_variation where id = bare_variation;
    raise exception 'id squatting: user A relocated their variation onto an id of their choosing';
  exception when insufficient_privilege then null; -- expected
  end;
  if not exists (select 1 from variations where id = bare_variation) then
    raise exception 'id squatting: the refused relocation moved the variation anyway';
  end if;
  if exists (select 1 from variations where id = chosen_variation) then
    raise exception 'id squatting: an UPDATE occupied the caller-chosen variation id';
  end if;

  -- Positive controls, or the triggers have broken every ordinary edit. Note the
  -- second pair re-states the row's own id, which is what a PostgREST PATCH does
  -- (it sends the whole write row) and which must therefore still be allowed.
  update exercises set name = 'A relocatable lift (renamed)' where id = bare_exercise;
  if not exists (select 1 from exercises
                 where id = bare_exercise and name = 'A relocatable lift (renamed)') then
    raise exception 'regression: the immutable-id trigger blocked an ordinary exercise rename';
  end if;
  update variations set name = 'A relocatable variation (renamed)' where id = bare_variation;
  if not exists (select 1 from variations
                 where id = bare_variation and name = 'A relocatable variation (renamed)') then
    raise exception 'regression: the immutable-id trigger blocked an ordinary variation rename';
  end if;
  update exercises set id = bare_exercise, name = 'A relocatable lift (again)'
    where id = bare_exercise;
  if not exists (select 1 from exercises
                 where id = bare_exercise and name = 'A relocatable lift (again)') then
    raise exception 'regression: re-stating an owned exercise''s own id was refused';
  end if;
  update variations set id = bare_variation, name = 'A relocatable variation (again)'
    where id = bare_variation;
  if not exists (select 1 from variations
                 where id = bare_variation and name = 'A relocatable variation (again)') then
    raise exception 'regression: re-stating an owned variation''s own id was refused';
  end if;

  -- `user_id` is left to RLS rather than pinned by a trigger, which is only
  -- sound if update_own_* really does refuse to let an owned row be disowned or
  -- handed over. Asserted, not assumed. (Claiming a *curated* row is covered
  -- further up, where USING filters it out instead.)
  begin
    update exercises set user_id = null where id = bare_exercise;
    raise exception 'RLS hole: user A turned their own exercise into a curated row';
  exception when insufficient_privilege then null; -- expected
  end;
  begin
    update exercises set user_id = 'bbbbbbbb-0000-0000-0000-000000000001'
      where id = bare_exercise;
    raise exception 'RLS hole: user A handed their exercise to user B';
  exception when insufficient_privilege then null; -- expected
  end;
  begin
    update variations set user_id = null where id = bare_variation;
    raise exception 'RLS hole: user A turned their own variation into a curated row';
  exception when insufficient_privilege then null; -- expected
  end;
  begin
    update variations set user_id = 'bbbbbbbb-0000-0000-0000-000000000001'
      where id = bare_variation;
    raise exception 'RLS hole: user A handed their variation to user B';
  exception when insufficient_privilege then null; -- expected
  end;

  -- Curated rows must stay exempt from the trigger, otherwise a future catalog
  -- migration could not re-id one. Only the table owner can reach them, so this
  -- is checked from the owner's side below; here just confirm A still sees the
  -- curated row unowned after all of the above.
  if not exists (select 1 from exercises where id = curated_id and user_id is null) then
    raise exception 'RLS hole: the curated exercise no longer reads as curated';
  end if;

  delete from variations where id = bare_variation;
  delete from exercises where id in (bare_exercise, variation_parent);
end $$;

-- The trigger must not fire for curated rows: the seed migrations own those ids
-- and a future catalog migration may need to move one. Only the table owner can
-- write them, so this half runs with RLS out of the way.
reset role;
do $$
declare
  curated_id uuid := current_setting('smoke.curated_exercise')::uuid;
  moved uuid := 'c0ffee00-0000-4000-8000-00000000000c';
  owner_exercise uuid;
begin
  insert into exercises (id, name, muscle_group)
    values ('c0ffee00-0000-4000-8000-00000000000b', 'A curated re-id probe', 'Back')
    returning id into owner_exercise;
  if owner_exercise <> 'c0ffee00-0000-4000-8000-00000000000b' then
    raise exception 'regression: the mint fired on a curated insert';
  end if;
  update exercises set id = moved where id = owner_exercise;
  if not exists (select 1 from exercises where id = moved) then
    raise exception 'regression: the immutable-id trigger blocked re-iding a curated exercise';
  end if;
  delete from exercises where id = moved;
  if not exists (select 1 from exercises where id = curated_id) then
    raise exception 'regression: the curated probe disturbed the real curated catalog';
  end if;
end $$;

-- Back to user A for the remaining blocks.
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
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

-- ── Machines (0023) ──────────────────────────────────────────────────────────
-- machines are strictly user-owned (no curated tier). Fixtures reference a
-- curated exercise on purpose: machines.exercise_id is NO ACTION, so a machine
-- on user A's own exercise would block the cascade test below, which deletes
-- that exercise. (Still impersonating user A here.)
do $$
declare
  curated_ex uuid;
  b_ex uuid := current_setting('smoke.b_exercise')::uuid;   -- B's private custom exercise
  a_machine uuid;
  corrected_set uuid := gen_random_uuid();
  missing_set uuid := gen_random_uuid();
begin
  -- Deterministic pick (ORDER BY, not a bare LIMIT) so the fixture is stable.
  select id into curated_ex from exercises where user_id is null order by id limit 1;
  if curated_ex is null then
    raise exception 'smoke setup: no curated exercise found for machine fixtures';
  end if;

  -- A defines a machine for themselves — must succeed.
  insert into machines (user_id, exercise_id, name)
    values ('aaaaaaaa-0000-0000-0000-000000000001', curated_ex, 'A machine')
    returning id into a_machine;
  perform set_config('smoke.a_machine', a_machine::text, true);
  perform set_config('smoke.machines_curated_ex', curated_ex::text, true);

  -- BAK-345: preference changes leave the usage history untouched.
  perform public.prefer_machine(a_machine, curated_ex);
  if not exists (select 1 from machines where id = a_machine and preferred_at is not null) then
    raise exception 'A could not choose their own preferred machine';
  end if;

  -- A must not mint a machine owned by B.
  begin
    insert into machines (user_id, exercise_id, name)
      values ('bbbbbbbb-0000-0000-0000-000000000001', curated_ex, 'smuggled machine');
    raise exception 'RLS hole: user A inserted a machine owned by user B';
  exception when insufficient_privilege then null; -- expected
  end;

  -- A must not pin a machine to B's PRIVATE exercise. This is the load-bearing
  -- reference-ownership clause of own_machines: without it the NO ACTION
  -- exercise_id FK (invisible to B under RLS) blocks B's exercise delete — and,
  -- via the auth.users cascade, B's account deletion — forever. Mirrors 0022's
  -- variation re-parent assertion.
  begin
    insert into machines (user_id, exercise_id, name)
      values ('aaaaaaaa-0000-0000-0000-000000000001', b_ex, 'pin on B private exercise');
    raise exception 'RLS hole: user A pinned a machine to user B''s private exercise';
  exception when insufficient_privilege then null; -- expected
  end;

  -- …and can't reach there by UPDATE either (WITH CHECK re-validates the new
  -- exercise_id, USING alone would let the row escape).
  begin
    update machines set exercise_id = b_ex where id = a_machine;
    raise exception 'RLS hole: user A re-pointed their machine at user B''s exercise';
  exception when insufficient_privilege then null; -- expected
  end;

  -- Happy path for the 0023 session_sets clause: tagging your own set with
  -- your own machine works.
  insert into session_sets (id, session_id, exercise_id, machine_id, reps, weight, type, "order")
    values (corrected_set, 'aaaaaaaa-0000-0000-0000-0000000000c0', curated_ex, a_machine, 10, 50, 'working', 0);

  -- Replay the original buffered finish after a successful correction and a
  -- lost acknowledgement. The missing child arrives and the correction wins.
  update session_sets set reps = 7, weight = 45 where id = corrected_set;
  insert into session_sets (id, session_id, exercise_id, machine_id, reps, weight, type, "order")
    values (corrected_set, 'aaaaaaaa-0000-0000-0000-0000000000c0', curated_ex, a_machine, 10, 50, 'working', 0),
           (missing_set, 'aaaaaaaa-0000-0000-0000-0000000000c0', curated_ex, a_machine, 8, 40, 'working', 1)
    on conflict (id) do nothing;
  if not exists (select 1 from session_sets where id = corrected_set and reps = 7 and weight = 45)
     or not exists (select 1 from session_sets where id = missing_set and reps = 8 and weight = 40) then
    raise exception 'Buffered finish lost a correction or a missing set';
  end if;

  -- A must not tag a set logged for a DIFFERENT exercise with this machine —
  -- the composite (machine_id, exercise_id) FK (0023). RLS passes (A owns the
  -- session, the exercise and the machine); the composite FK is what rejects
  -- it, so this is a foreign_key_violation, not insufficient_privilege. Without
  -- the composite key a mismatched tag would silently skew machine-scoped
  -- history/seed math.
  begin
    insert into session_sets (session_id, exercise_id, machine_id, reps, weight, type, "order")
      values ('aaaaaaaa-0000-0000-0000-0000000000c0',
              current_setting('smoke.a_exercise')::uuid, a_machine, 8, 40, 'working', 1);
    raise exception 'integrity hole: a machine tagged a set for a different exercise';
  exception when foreign_key_violation then null; -- expected
  end;
end $$;

-- ── Become user B: machines isolation ────────────────────────────────────────
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

do $$
declare
  a_machine uuid := current_setting('smoke.a_machine')::uuid;
  curated_ex uuid := current_setting('smoke.machines_curated_ex')::uuid;
begin
  -- B can't see A's machine at all.
  if exists (select 1 from machines where id = a_machine) then
    raise exception 'RLS leak: user B can read user A''s machines';
  end if;

  -- B must not tag their set with A's machine — the 0023 WITH CHECK clause on
  -- own_session_sets. The machine row is invisible to B, so the reference is
  -- rejected (FK checks alone would pass: they bypass RLS).
  begin
    insert into session_sets (session_id, exercise_id, machine_id, reps, weight, type, "order")
      values ('bbbbbbbb-0000-0000-0000-0000000000c0', curated_ex, a_machine, 10, 50, 'working', 0);
    raise exception 'RLS hole: user B tagged a set with user A''s machine';
  exception when insufficient_privilege then null; -- expected
  end;

  begin
    perform public.prefer_machine(a_machine, curated_ex);
    raise exception 'RLS hole: B preferred another user''s machine';
  exception when raise_exception then
    if sqlerrm <> 'Machine unavailable' then raise; end if;
  end;

  -- B defacing A's machine matches zero visible rows. Wrapped like every other
  -- mutation assertion in this file: a policy variant that *rejects* rather than
  -- silently no-ops must still fail with a named assertion, not a raw 42501.
  begin
    update machines set name = 'defaced' where id = a_machine;
  exception when insufficient_privilege then null; -- either outcome is fine; the A block confirms survival
  end;
end $$;

-- back to user A (also the impersonation the cascade section below expects)
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;

do $$
declare
  a_machine uuid := current_setting('smoke.a_machine')::uuid;
begin
  if not exists (select 1 from machines where id = a_machine and name = 'A machine') then
    raise exception 'RLS hole: user B defaced (or removed) user A''s machine';
  end if;
end $$;

-- A lasting change preserves the slot and its reps and clears incompatible loads.
do $$
declare
  workout uuid := 'aaaaaaaa-0000-0000-0000-0000000000b0';
  curl uuid := 'a2ed8c67-645e-5a50-a6fd-9017525ffdf5';
  seated uuid := '5c41a9c9-aff0-56af-a6d5-5192a9814c4d';
  lying uuid := '67137172-4eb2-43c7-ad18-49443c292956';
  slot_id uuid := gen_random_uuid();
  spec_id uuid := gen_random_uuid();
begin
  insert into workout_exercises(id, workout_id, exercise_id, variation_id, "order")
    values (slot_id, workout, curl, seated, 32);
  insert into set_specs(id, workout_exercise_id, reps, rir, type, "order", weight)
    values (spec_id, slot_id, 12, 2, 'working', 0, 62);
  perform public.set_usual_workout_position(workout, slot_id, curl, lying);
  if not exists (select 1 from set_specs where id = spec_id and reps = 12 and weight is null)
      or not exists (select 1 from workout_exercises where id = slot_id and variation_id = lying) then
    raise exception 'The changed position inherited an incompatible load or lost the prescription';
  end if;
  update set_specs set weight = 31 where id = spec_id;
  perform public.set_usual_workout_position(workout, slot_id, curl, lying);
  if not exists (select 1 from set_specs where id = spec_id and weight = 31) then
    raise exception 'The same position lost its prescribed load';
  end if;
  perform set_config('request.jwt.claims','{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}',true);
  begin
    perform public.set_usual_workout_position(workout, slot_id, curl, seated);
    raise exception 'Another account changed a workout position';
  exception when no_data_found then null;
  end;
  perform set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}',true);
end $$;

-- A real curl swap, a personal target and an experimental response belong to A.
insert into position_pairs (user_id, exercise_id, first_id, second_id) values
  (auth.uid(), 'a2ed8c67-645e-5a50-a6fd-9017525ffdf5',
   '5c41a9c9-aff0-56af-a6d5-5192a9814c4d', '67137172-4eb2-43c7-ad18-49443c292956');
insert into muscle_coverage_preferences values (auth.uid(), '{"targets":{"Hamstrings":8}}');
insert into muscle_coverage_responses values
  ('aaaaaaaa-0000-0000-0000-0000000000f0', auth.uid(), now(), '{"decision":"dismissed"}');
update sessions set ended_at = now(), workout_name = 'Lower A' where id = 'aaaaaaaa-0000-0000-0000-0000000000c0';
insert into session_sets (id, session_id, exercise_id, variation_id, reps, weight, type, "order")
values ('aaaaaaaa-0000-0000-0000-000000000041', 'aaaaaaaa-0000-0000-0000-0000000000c0',
        'a2ed8c67-645e-5a50-a6fd-9017525ffdf5', '67137172-4eb2-43c7-ad18-49443c292956', 8, 30, 'working', 41);
do $$ begin
  if not exists (select 1 from last_position_performance('a2ed8c67-645e-5a50-a6fd-9017525ffdf5',
      '5c41a9c9-aff0-56af-a6d5-5192a9814c4d', '67137172-4eb2-43c7-ad18-49443c292956')
      where workout_name = 'Lower A' and variation_id = '67137172-4eb2-43c7-ad18-49443c292956'
        and session_id = 'aaaaaaaa-0000-0000-0000-0000000000c0'
        and set_id = 'aaaaaaaa-0000-0000-0000-000000000041' and set_order = 41) then
    raise exception 'Missing performed lying curl';
  end if;
  perform set_config('request.jwt.claims','{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}',true);
  if exists (select 1 from position_pairs) or exists (select 1 from muscle_coverage_preferences)
      or exists (select 1 from muscle_coverage_responses)
      or exists (select 1 from last_position_performance('a2ed8c67-645e-5a50-a6fd-9017525ffdf5',
      '5c41a9c9-aff0-56af-a6d5-5192a9814c4d', '67137172-4eb2-43c7-ad18-49443c292956')) then
    raise exception 'Another account can read rotation or coverage data';
  end if;
  perform set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}',true);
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

-- A can round-trip ordered slots (including repeats), B sees only B's configuration.
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claims',
    '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
end $$;
insert into rolling_cycles(user_id, workout_ids, rest_weekdays, started_at)
values (auth.uid(), array['aaaaaaaa-0000-0000-0000-0000000000b0'::uuid,
                          'aaaaaaaa-0000-0000-0000-0000000000b0'::uuid], array[7], now());
do $$ begin
  if (select cardinality(workout_ids) from rolling_cycles where user_id = auth.uid()) is distinct from 2 then
    raise exception 'Rolling cycle did not preserve repeated slots';
  end if;
  perform set_config('request.jwt.claims',
    '{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}', true);
  if exists(select 1 from rolling_cycles) then
    raise exception 'A rolling cycle was visible outside its owner account';
  end if;
end $$;

rollback;

\echo ok: RLS smoke checks passed (all fixtures rolled back)
