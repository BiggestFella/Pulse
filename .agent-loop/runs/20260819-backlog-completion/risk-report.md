# Risk report — 20260819-backlog-completion (PR #84)

Scope: BAK-312 (incorporated from PR #82), BAK-310, BAK-311 on branch
`claude/pulse-backlog-completion-ntlh6m`.

## Highest applicable risk class: **HIGH** → deep-review panel required before merge

Touched-path matches against `.agent-loop/risk.yml`:

| Path | Class |
|---|---|
| `supabase/migrations/0023_machines.sql` | **high** (`supabase/`) |
| `scripts/ci-rls-smoke.sql` | high by association (RLS coverage; not an explicitly listed path) |
| `Pulse/Core/Data/**` (MachineRepository, SupabaseMachineRepository, InMemory*, Rows/WriteRows, MachinePhotoStore, ActiveWorkoutRepositories, Mocks) | **high** (`pulse/core/data/`) |
| `Pulse/App/*`, `Pulse/Features/ActiveWorkout/**`, `Pulse/Core/Models`, `Pulse/Core/Workout` | medium (`pulse/`) |
| `PulseTests/**`, `PulseUITests/**`, `docs/**` | low |

No task labels set on the Linear tickets (no `risk:*` labels present).

## RLS surface changed

- New table `machines` with `own_machines` policy (owner-only, `to
  authenticated`, reference-ownership WITH CHECK on `exercise_id`).
- `own_session_sets` recreated with a new `machine_id` reference-ownership
  clause (0022's clauses carried verbatim).
- Cross-user isolation covered both directions in `scripts/ci-rls-smoke.sql`
  (runs in CI's `migration-checks` job via `supabase db reset` + smoke).

## Irreversible outward actions

**None performed by this PR.** One is *pending after merge* and stops for
Leon per `.agent-loop/risk.yml` (`apply_supabase_migration` is
`always_confirm`): `supabase/migrations/0023_machines.sql` must be applied to
the live Supabase project by hand. Until it is, the app's session save writes
`machine_id` and session reads select it, which the live schema will reject —
same merge-first/apply-after posture as 0022 (see digest entry for PR #81).

## Task-vs-diff risk match

The tickets are feature work (medium on their face); the diff's data-layer +
migration surface raises it to high. Consistent with expectations for a
logging-schema feature; no unexplained high-risk files touched.
