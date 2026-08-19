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
the live Supabase project by hand. Until it is, **every finished workout
fails to save** — `SessionSetWriteRow` always encodes `machine_id`
(explicit null for untagged sets, required for uniform bulk keys), so
PostgREST rejects the write with PGRST204 for all users, not only those who
tag a machine (a strictly larger blast radius than 0022, which only broke
catalog *reads*). Session *reads* are unaffected (`SessionSetReadRow.machineId`
is optional → `decodeIfPresent` → nil). No data loss: `BufferedSessionWriter`
buffers to the durable `PendingSessionStore` before the remote write and
quarantines a hard error with the pending-sync banner + user retry — but
nothing syncs until the migration is applied. Treat merge + apply as one
ordered step. Same merge-first/apply-after posture as 0022 (digest, PR #81).

## Pre-existing bug found mid-work (file as Backlog, not fixed here)

The security deep-review, standing up a real Postgres cluster, found that
`delete from auth.users` (account deletion) **already fails on `main`** for
any user who put a custom exercise (0022) into one of their workouts:
`workout_exercises.exercise_id` is NO ACTION and, by cascade-event ordering,
its check fires before the nested `programs → workouts → workout_exercises`
cascade clears the row (FK 23503). 0023 does **not** worsen this (machines
are safe by the same ordering analysis — their cascade is a top-level event),
so it is not a blocker for this PR, but per CLAUDE.md it must be filed as its
own Backlog issue (candidate fix: `on delete cascade` on
`workout_exercises.exercise_id`, or a `before delete on auth.users` cleanup).
**Linear write access was denied in this session — flagged to Leon to file.**

## Task-vs-diff risk match

The tickets are feature work (medium on their face); the diff's data-layer +
migration surface raises it to high. Consistent with expectations for a
logging-schema feature; no unexplained high-risk files touched.
