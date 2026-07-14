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

rollback;

\echo ok: RLS smoke checks passed (all fixtures rolled back)
