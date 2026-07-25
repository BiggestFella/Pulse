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
  if not exists (select 1 from variations where id = 'aaaaaaaa-0000-0000-0000-0000000000e1') then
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

  begin
    update exercises set archived_at = now() where id = curated_id;
    if found then
      raise exception 'RLS hole: user A archived a curated exercise';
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
    update variations set name = 'defaced' where id = 'bbbbbbbb-0000-0000-0000-0000000000e1';
    if found then
      raise exception 'RLS hole: user A updated user B''s custom variation';
    end if;
  exception when insufficient_privilege then null; -- also acceptable
  end;

  begin
    delete from variations where id = 'bbbbbbbb-0000-0000-0000-0000000000e1';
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

rollback;

\echo ok: RLS smoke checks passed (all fixtures rolled back)
