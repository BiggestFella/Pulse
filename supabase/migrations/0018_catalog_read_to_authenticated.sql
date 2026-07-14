-- BAK-225: the catalog read policies from 0002 said "readable by any
-- authenticated client" but omitted a TO clause, so they applied to the `anon`
-- role too — anyone holding the anon key (extractable from any app build)
-- could enumerate the exercise catalog without signing in.
--
-- Recreate both policies scoped TO authenticated. Catalog writes stay locked
-- down (no insert/update/delete policies exist, which is correct). DROP +
-- CREATE never disables RLS — a policy-less RLS table denies by default, so
-- there is no permissive window. Migration file only — applying to the live
-- project is a manual, human-gated step.

drop policy if exists "read_exercises" on exercises;
create policy "read_exercises" on exercises
  for select
  to authenticated
  using (true);

drop policy if exists "read_variations" on variations;
create policy "read_variations" on variations
  for select
  to authenticated
  using (true);
