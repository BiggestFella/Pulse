#!/usr/bin/env bash
#
# ci-rls-smoke.sh (BAK-226): run the cross-user RLS smoke test against the
# local Supabase stack (start it first: `supabase start && supabase db reset`).
# Connects as the postgres superuser; the SQL script impersonates two fake
# authenticated users and rolls every fixture back, so it never dirties data.
#
# Override DB_URL to point at a non-default local stack.
#
set -euo pipefail

cd "$(dirname "$0")/.."

# supabase/config.toml: [db] port = 54322; local dev credentials are fixed.
DB_URL="${DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"

psql "$DB_URL" --no-psqlrc --quiet -v ON_ERROR_STOP=1 -f scripts/ci-rls-smoke.sql
