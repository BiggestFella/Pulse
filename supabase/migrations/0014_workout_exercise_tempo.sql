-- Renumbered 0012 -> 0014 (BAK-212): the prefix collided with
-- 0012_leg_press_vertical_horizontal.sql. Content unchanged; already applied to
-- the live DB under its old name (reconcile with `supabase migration repair`).
-- BAK-69: optional per-exercise tempo prescription.
-- One nullable text column holds the canonical "E-PB-C-PT" form (e.g. "3-1-1-0").
-- NULL = no tempo prescribed. Mirrors WorkoutExercise.tempo: Tempo? in
-- Pulse/Core/Models/WorkoutModels.swift; the Swift row DTO converts the string
-- to/from Tempo via Tempo.canonical / Tempo(canonical:). Additive-nullable, so
-- legacy rows read back as nil (mirrors the 0004_session_sets_variation pattern).
alter table workout_exercises add column tempo text;

comment on column workout_exercises.tempo is
  'Canonical 4-part tempo "E-PB-C-PT" (e.g. 3-1-1-0); NULL = no tempo. Maps to WorkoutExercise.tempo.';
