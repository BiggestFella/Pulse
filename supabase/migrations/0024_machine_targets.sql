-- Machine setup metadata. Existing sets retain their historical total-load meaning.
alter table public.machines
  add column if not exists notes text not null default '',
  add column if not exists loads_kg double precision[] not null default '{}',
  add column if not exists convention text not null default 'total'
    check (convention in ('total','per_hand','per_leg')),
  add column if not exists preferred_at timestamptz;

alter table public.session_sets add column if not exists load_convention text not null
  default 'total' check (load_convention in ('total','per_hand','per_leg'));

-- Preserve the old initial choice once. Subsequent one-off switches only write
-- session_sets. Never re-seed an exercise that already has a saved preference.
with ranked as (
  select distinct on (m.user_id,m.exercise_id) m.id, m.user_id, m.exercise_id
  from public.session_sets ss
  join public.sessions s on s.id = ss.session_id
  join public.machines m on m.id = ss.machine_id and m.user_id = s.user_id
  where m.archived_at is null
  order by m.user_id, m.exercise_id, s.started_at desc, ss."order" desc, m.id
)
update public.machines m set preferred_at = now() from ranked r
where m.id = r.id and not exists (
  select 1 from public.machines other where other.user_id = r.user_id
  and other.exercise_id = r.exercise_id and other.preferred_at is not null
);

-- Server time orders explicit selections across devices. This updates a single
-- row under the existing owner RLS policy. The most recent active choice wins.
create or replace function public.prefer_machine(machine uuid, exercise uuid)
returns void language plpgsql security invoker set search_path = '' as $$
begin
  update public.machines set preferred_at = clock_timestamp()
   where id = machine and exercise_id = exercise and archived_at is null
     and user_id = (select auth.uid());
  if not found then raise exception 'Machine unavailable'; end if;
end $$;
revoke all on function public.prefer_machine(uuid,uuid) from public, anon;
grant execute on function public.prefer_machine(uuid,uuid) to authenticated;

create index if not exists idx_session_sets_working_setup
  on public.session_sets (exercise_id, variation_id, machine_id, load_convention, session_id)
  where type = 'working';
