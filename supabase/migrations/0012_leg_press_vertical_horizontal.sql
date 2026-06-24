-- Split Leg Press into two machines: the existing one becomes "Vertical Leg
-- Press" (rename only — keeps its variations AND all logged history, since the
-- ids are unchanged), plus a new "Horizontal Leg Press" parent. Each carries the
-- same Mid/Wide/Narrow stance variations. Idempotent.

-- 1. Rename existing Leg Press -> Vertical Leg Press (history stays attached).
update exercises set name = 'Vertical Leg Press'
  where id = 'bd6c9cd0-92de-5a5a-a7d0-cabfdcb20b27';

-- 2. New parent: Horizontal Leg Press, with the same three stance variations.
insert into exercises (id, name, muscle_group) values
  ('45c45268-fd4e-5739-a73f-1921e2ea7767', 'Horizontal Leg Press', 'Legs')
on conflict (id) do nothing;

insert into variations (id, exercise_id, name, equipment) values
  ('e9032b19-5244-5e9c-b756-78dff5dfe20e', '45c45268-fd4e-5739-a73f-1921e2ea7767', 'Mid Stance'   , 'Machine'),
  ('8265397b-f68f-5193-b4bc-ed2d48238f08', '45c45268-fd4e-5739-a73f-1921e2ea7767', 'Wide Stance'  , 'Machine'),
  ('1cabefc6-5e18-5ed8-a22c-4aaccd0ff6a8', '45c45268-fd4e-5739-a73f-1921e2ea7767', 'Narrow Stance', 'Machine')
on conflict (id) do nothing;

-- 3. Default Horizontal Leg Press to Mid Stance (matches Vertical's default).
update exercises set default_variation_id = 'e9032b19-5244-5e9c-b756-78dff5dfe20e'
  where id = '45c45268-fd4e-5739-a73f-1921e2ea7767';
