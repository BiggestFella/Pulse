-- Add an optional per-set planned weight target to set_specs (BAK-235).
-- Completes BAK-185: the active-session weight seed now has a real planned
-- source (suggestion → planned target → this-session → history → 0) instead of
-- the removed hardcoded sample table.
-- Nullable: NULL = no target prescribed (the app stores NULL, never 0 — a zero
-- entry clears the target). Canonical unit is ALWAYS kg (BAK-239: lb is a
-- display/input conversion only). `numeric` mirrors session_sets.weight.
alter table set_specs
  add column weight numeric check (weight >= 0);

comment on column set_specs.weight is
  'Planned weight target in kg; NULL = no target. Maps to SetSpec.weight (BAK-235).';
