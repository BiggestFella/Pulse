-- New rows use "order" for performed sequence and template_order for the
-- original prescription. Legacy rows only recorded a planned order; leave
-- their new column NULL rather than inferring how the session was performed.
alter table public.session_sets add column if not exists template_order integer
    check (template_order >= 0);
