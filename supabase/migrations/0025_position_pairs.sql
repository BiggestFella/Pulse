-- Each lifter opts into exactly two positions for an exercise.
create table public.position_pairs (
    user_id uuid not null references auth.users(id) on delete cascade,
    exercise_id uuid not null references public.exercises(id) on delete cascade,
    first_id uuid not null references public.variations(id) on delete cascade,
    second_id uuid not null references public.variations(id) on delete cascade,
    primary key (user_id, exercise_id),
    check (first_id <> second_id)
);

alter table public.position_pairs enable row level security;
create policy own_position_pairs on public.position_pairs for all to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid())
    and exists (select 1 from public.exercises e where e.id = position_pairs.exercise_id and e.archived_at is null)
    and exists (select 1 from public.variations v where v.id = first_id and v.exercise_id = position_pairs.exercise_id and v.archived_at is null)
    and exists (select 1 from public.variations v where v.id = second_id and v.exercise_id = position_pairs.exercise_id and v.archived_at is null));
grant select, insert, update, delete on public.position_pairs to authenticated;

-- Filtering the pair before limiting keeps the answer correct even after many
-- warmups, a third variation, or a correction on an older training day.
create function public.last_position_performance(exercise uuid, first_position uuid, second_position uuid)
returns table (variation_id uuid, trained_at timestamptz, workout_name text,
               session_id uuid, set_id uuid, set_order integer)
language sql stable security invoker set search_path = ''
as $$
    select ss.variation_id, s.started_at, s.workout_name, s.id, ss.id, ss."order"
    from public.session_sets ss join public.sessions s on s.id = ss.session_id
    where s.user_id = (select auth.uid()) and s.ended_at is not null
      and ss.exercise_id = exercise and ss.variation_id in (first_position, second_position)
      and ss.type in ('working', 'amrap', 'failure') and ss.reps > 0
    order by s.started_at desc, s.id, ss."order" desc, ss.id
    limit 1;
$$;
revoke all on function public.last_position_performance(uuid,uuid,uuid) from public, anon;
grant execute on function public.last_position_performance(uuid,uuid,uuid) to authenticated;

-- Lock the slot and update its movement and incompatible weight targets together.
create function public.set_usual_workout_position(workout uuid, slot uuid, exercise uuid, variation uuid)
returns void language plpgsql security invoker set search_path = ''
as $$
declare
    original public.workout_exercises%rowtype;
begin
    select * into strict original from public.workout_exercises w
    where w.workout_id = workout and w.id = slot for update;

    if original.exercise_id is not distinct from exercise
        and original.variation_id is not distinct from variation then
        return;
    end if;
    if not exists (select 1 from public.exercises e where e.id = exercise and e.archived_at is null)
        or (variation is not null and not exists (select 1 from public.variations v
            where v.id = variation and v.exercise_id = exercise and v.archived_at is null)) then
        raise exception 'The selected movement is unavailable';
    end if;
    update public.workout_exercises set exercise_id = exercise, variation_id = variation where id = slot;
    update public.set_specs set weight = null where workout_exercise_id = slot and weight is not null;
end;
$$;
revoke all on function public.set_usual_workout_position(uuid,uuid,uuid,uuid) from public, anon;
grant execute on function public.set_usual_workout_position(uuid,uuid,uuid,uuid) to authenticated;
