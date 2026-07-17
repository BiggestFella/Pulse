-- Split Leg Curl into two variations: the existing "Machine" variation
-- becomes "Seated" (rename only — keeps its id, so all logged history and the
-- exercise's default_variation_id keep resolving to it unchanged), plus a new
-- "Lying" variation. Idempotent.

-- 1. Rename existing Machine variation -> Seated (history stays attached).
update variations set name = 'Seated'
  where id = '5c41a9c9-aff0-56af-a6d5-5192a9814c4d';

-- 2. New variation: Lying Leg Curl, same equipment (Machine).
insert into variations (id, exercise_id, name, equipment) values
  ('67137172-4eb2-43c7-ad18-49443c292956', 'a2ed8c67-645e-5a50-a6fd-9017525ffdf5', 'Lying', 'Machine')
on conflict (id) do nothing;

-- default_variation_id for Leg Curl already points at the renamed Seated
-- variation's id (set in 0005) — no change needed.
