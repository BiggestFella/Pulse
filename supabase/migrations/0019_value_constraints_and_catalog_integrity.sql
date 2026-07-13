-- BAK-233 (1+3): value constraints on logged/planned data, and a composite FK
-- so exercises.default_variation_id can only point at one of that exercise's
-- own variations.
--
-- The anon key ships in every app build, so any direct API write can insert
-- junk (negative reps, absurd units) that silently corrupts stats/PR math or
-- breaks app decoding. Bounds below match what the app legitimately writes:
--   - reps/weight >= 0: the builder steppers floor at 0 and weight 0 is a real
--     value (bodyweight sets render as "BW"); warmups are ordinary rows.
--   - rir >= 0 mirrors the existing session_sets.rir check from 0013.
--   - units: Units enum is kg today, 'lb' is the planned toggle (BAK-239).
--   - default_rest_seconds 15..600 mirrors workouts.rest_seconds from 0010.
--
-- Every ALTER uses NOT VALID + VALIDATE CONSTRAINT: existing rows might
-- predate these rules (live DB has hand-imported history), and VALIDATE takes
-- a weaker lock than a validating ADD. If a VALIDATE fails on the live DB,
-- fix the offending rows and re-run just that VALIDATE — the constraint
-- already guards new writes meanwhile. In-repo seed data was inspected and
-- satisfies all of these. Migration file only — applying to the live project
-- is a manual, human-gated step.

-- ── 1a. set_specs: planned reps/rir ──────────────────────────────────────────
alter table set_specs
  add constraint set_specs_reps_nonnegative check (reps >= 0) not valid;
alter table set_specs validate constraint set_specs_reps_nonnegative;

alter table set_specs
  add constraint set_specs_rir_nonnegative check (rir >= 0) not valid;
alter table set_specs validate constraint set_specs_rir_nonnegative;

-- ── 1b. session_sets: logged reps/weight (rir already checked in 0013) ──────
alter table session_sets
  add constraint session_sets_reps_nonnegative check (reps >= 0) not valid;
alter table session_sets validate constraint session_sets_reps_nonnegative;

alter table session_sets
  add constraint session_sets_weight_nonnegative check (weight >= 0) not valid;
alter table session_sets validate constraint session_sets_weight_nonnegative;

-- ── 1c. user_settings: units vocabulary + sane rest default ─────────────────
alter table user_settings
  add constraint user_settings_units_valid check (units in ('kg','lb')) not valid;
alter table user_settings validate constraint user_settings_units_valid;

alter table user_settings
  add constraint user_settings_rest_seconds_range
  check (default_rest_seconds between 15 and 600) not valid;
alter table user_settings validate constraint user_settings_rest_seconds_range;

-- ── 1d. workouts.weekdays: no duplicate entries ──────────────────────────────
-- CHECK can't contain a subquery directly, so the dedup test lives in a tiny
-- IMMUTABLE helper. Element range (each in 1..7) is already enforced by the
-- `weekdays_valid` constraint from 0009.
create or replace function weekdays_are_unique(days int[])
returns boolean
language sql
immutable
as $$
  select coalesce(array_length(days, 1), 0)
       = (select count(distinct d) from unnest(days) as d);
$$;

alter table workouts
  add constraint workouts_weekdays_unique
  check (weekdays_are_unique(weekdays)) not valid;
alter table workouts validate constraint workouts_weekdays_unique;

-- ── 3. exercises.default_variation_id must belong to the same exercise ──────
-- (id, exercise_id) is trivially unique (id is the PK) but the composite
-- unique constraint is required as the FK target.
alter table variations
  add constraint variations_id_exercise_id_key unique (id, exercise_id);

-- MATCH SIMPLE semantics: rows with default_variation_id NULL pass unchecked.
alter table exercises
  add constraint exercises_default_variation_same_exercise
  foreign key (default_variation_id, id)
  references variations (id, exercise_id) not valid;
alter table exercises validate constraint exercises_default_variation_same_exercise;

-- The composite FK subsumes the original single-column FK from 0002 (which
-- only guaranteed the variation exists, not that it belongs to this
-- exercise); drop the now-redundant constraint. Delete behaviour is unchanged:
-- both are NO ACTION, so a variation still can't be removed while it is some
-- exercise's default.
alter table exercises
  drop constraint if exists exercises_default_variation_id_fkey;
