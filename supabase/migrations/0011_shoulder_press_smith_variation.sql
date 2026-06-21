-- BAK-27: add Shoulder Press → Smith (history-import follow-up, round 2).
-- Sheet2's last block logs "Smith machine shoulder press" and no Smith variation
-- existed (only Seated Machine / Standing Machine / DBs). Mirrors the Smith
-- variations Incline & Flat Chest Press already carry. Idempotent.

insert into variations (id, exercise_id, name, equipment) values
  ('b07f79c3-53f7-5d93-a2d6-d1e8d1440482', 'ba11b697-5f0a-4c8c-ab39-37669ec0d154', 'Smith', 'Smith Machine')
on conflict (id) do nothing;
