-- A cycle begins when chosen. The order is independent of template weekday settings.
create table public.rolling_cycles (
    user_id uuid primary key references auth.users(id) on delete cascade,
    workout_ids uuid[] not null check (cardinality(workout_ids) > 0),
    rest_weekdays integer[] not null default '{}' check (rest_weekdays <@ array[1,2,3,4,5,6,7]),
    started_at timestamptz not null
);
alter table public.rolling_cycles enable row level security;
create policy "user manages own cycle" on public.rolling_cycles
    for all to authenticated using ((select auth.uid()) = user_id)
    with check ((select auth.uid()) = user_id);
grant select, insert, update, delete on public.rolling_cycles to authenticated;

-- NULL preserves the original meaning for sessions logged before rotation tracking.
alter table public.sessions add column counts_toward_rotation boolean;
