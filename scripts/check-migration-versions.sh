#!/usr/bin/env bash
#
# check-migration-versions.sh — fail if two files in supabase/migrations/ share
# the same numeric version prefix (BAK-212). The Supabase CLI keys applied
# migrations by that prefix (a primary key in supabase_migrations.schema_migrations),
# so duplicates make `db reset` / `db push` error or silently skip one file.
#
# Usage: ./scripts/check-migration-versions.sh   (run from anywhere; CI-friendly)
#
set -euo pipefail

MIGRATIONS_DIR="$(cd "$(dirname "$0")/.." && pwd)/supabase/migrations"

dupes="$(ls "$MIGRATIONS_DIR" | grep -E '\.sql$' | cut -d_ -f1 | sort | uniq -d)"

if [ -n "$dupes" ]; then
  echo "error: duplicate migration version prefix(es) in supabase/migrations:" >&2
  for v in $dupes; do
    ls "$MIGRATIONS_DIR" | grep -E "^${v}_" | sed 's/^/  /' >&2
  done
  echo "Renumber the newer file to the next free version (see BAK-212)." >&2
  exit 1
fi

echo "ok: migration version prefixes are unique."
