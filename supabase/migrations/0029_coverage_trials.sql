-- Preferences and responses are personal. Trials never rewrite workout templates.
create table public.muscle_coverage_preferences (
    user_id uuid primary key references auth.users(id) on delete cascade,
    settings jsonb not null check (jsonb_typeof(settings) = 'object')
);
create table public.muscle_coverage_responses (
    id uuid primary key,
    user_id uuid not null references auth.users(id) on delete cascade,
    recorded_at timestamptz not null,
    response jsonb not null check (jsonb_typeof(response) = 'object')
);
create index muscle_coverage_responses_recent on public.muscle_coverage_responses (user_id, recorded_at desc);
alter table public.muscle_coverage_preferences enable row level security;
alter table public.muscle_coverage_responses enable row level security;
create policy own_coverage_preferences on public.muscle_coverage_preferences for all to authenticated
using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy own_coverage_responses on public.muscle_coverage_responses for all to authenticated
using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.muscle_coverage_preferences, public.muscle_coverage_responses to authenticated;
