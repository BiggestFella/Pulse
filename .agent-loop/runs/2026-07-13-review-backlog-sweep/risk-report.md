# Risk Report — review-backlog sweep (PR #76)

**Highest risk class: HIGH** per `.agent-loop/risk.yml`.

Matched high-risk paths: `supabase/` (migrations 0013–0020, RLS policy rewrites),
`.github/workflows/ci.yml`, `pulse/core/data/` (repositories, offline cache,
write rows), `auth` (AuthGateway, signup config). Matched high-risk labels:
`database`, `migration`, `supabase`, `security` (BAK-186/203/223/225).

**Irreversible outward actions performed by this branch: none.**
Deferred outward actions requiring Leon's explicit yes/no before/after merge:
- `apply_supabase_migration` — migrations 0013–0020 are file-only; applying to
  the live project is manual. 0013/0014 renames additionally require
  `supabase migration repair` on the remote history table first.
- Rotate the dev Supabase password (BAK-203 — already shipped in old builds).
- Hosted-dashboard auth parity for BAK-225 (signup off, min password length).

**Merge policy consequence:** high risk ⇒ auto-merge only after the
`deep-review` adversarial panel. The panel (multi-agent workflow) was not run
in this session; per policy the merge is HELD and logged to the digest. PR #76
stays a draft for human review/merge.
