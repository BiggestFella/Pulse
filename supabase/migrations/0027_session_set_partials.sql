-- Full-range reps remain the input to volume, PR and progression calculations.
alter table public.session_sets add column if not exists partial_reps integer
    check (partial_reps > 0);
