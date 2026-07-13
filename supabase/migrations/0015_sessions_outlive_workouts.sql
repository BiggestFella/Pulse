-- BAK-211: logged history must outlive template deletion.
--
-- sessions.workout_id was `not null references workouts(id)` with no ON DELETE
-- action (RESTRICT by default), so one logged session blocked deleting its
-- workout — and, through the ON DELETE CASCADEs, its parent program and any
-- containing folder. Decision (option A): sessions keep living when their
-- template goes away.
--
--   1. workout_id becomes nullable with ON DELETE SET NULL.
--   2. A denormalized `workout_name` snapshot is added so History / Session
--      Detail still read sensibly after the source workout is gone. Backfilled
--      from the current template names; the app stamps it on every new insert.
--
-- Additive + backfill only — no rows are deleted and existing non-null
-- workout_id values are untouched, so this is safe to apply to the live DB.
-- The app (WorkoutSession.workoutName, SessionReadRow/write rows) handles both
-- null and non-null workout_id.

-- 1. History outlives the template: drop NOT NULL, switch to ON DELETE SET NULL.
alter table sessions alter column workout_id drop not null;

alter table sessions drop constraint sessions_workout_id_fkey;
alter table sessions add constraint sessions_workout_id_fkey
  foreign key (workout_id) references workouts(id) on delete set null;

-- 2. Denormalized display name, snapshotted at logging time.
alter table sessions add column workout_name text;

comment on column sessions.workout_name is
  'Workout name snapshotted when the session was logged; survives template deletion (workout_id goes NULL). Maps to WorkoutSession.workoutName.';

-- Backfill from the templates that still exist. Sessions whose workout was
-- already unreachable (none today — RESTRICT made that impossible) would stay
-- NULL and display as "Workout" in the app.
update sessions
   set workout_name = w.name
  from workouts w
 where w.id = sessions.workout_id
   and sessions.workout_name is null;
