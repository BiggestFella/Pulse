# Deep-review adversarial panel — 20260819-backlog-completion (PR #84)

High-risk work (`supabase/` + `pulse/core/data/`) → three independent
adversarial lenses, each briefed to refute the change. Round 1 ran against
head `6572352`.

## Round 1

### Correctness / data-integrity lens — FAIL → fixed

**BLOCKER (confirmed):** `loadPRBaselines()` and `loadSuggestion()` are
independent tasks racing on `lastWorkingWeights[exID]`, and BAK-311 made
their scoping diverge — `loadSuggestion` wrote the machine-scoped top weight
while `loadPRBaselines` still wrote the unscoped one. Whichever finished
last won. Under `-uiMock` this deterministically changed the warmup seed
from 62.5 → 60 (breaking the untouched BAK-29 regression test
`testMinusStepperDecrementsWeight`); on the live path the unscoped writer
could finish last and leak another machine's numbers into the seeds — the
exact miscalibration BAK-311 exists to prevent.

**Fix applied:** `loadPRBaselines` now seeds the slot's machine default
(`ensureMachines` + `seedDefaultMachine`) and scopes its write through the
same `machineScopedHistory` as `loadSuggestion`, restoring the invariant
that both writers compute the same value for the same key (residual race is
idempotent again). PR baselines (`bestEpley`) stay machine-agnostic per the
design doc.

Minor (fixed): stale doc comment on `machinesByExercise` referencing a
nonexistent `refreshMachines`. Minor (accepted): chip briefly renders the
untagged placeholder after a cold-launch restore until machines load;
cosmetic, self-correcting.

### Spec-fidelity / test lens — FAIL → fixed

**BLOCKER (same root cause, independently confirmed):** the partial machine
tagging of `MockHistoryRepository` (newest session tagged, heaviest older
set untagged) made machine-scoped filtering change every `-uiMock` seed
value. **Fix applied:** every mock set is now tagged with Machine A, so
scoping is a provable no-op under `-uiMock` — pre-existing UI-test values
(62.5-kg warmup seed and all suggestion numbers) are byte-identical to
pre-BAK-311. Unit-test wirings construct the model without `machineRepo`,
so they were and remain unaffected.

**MAJOR (fixed by documentation + follow-ups):** the History tab and
Session Detail were silently out of scope. The design doc now carries an
explicit "Surface scoping" section (History tab rows are already one-dated-
row-per-session; Session Detail aggregates per exercise so a per-set tag
doesn't fit its row shape) and files Session-Detail machine visibility as
follow-up #5.

**MAJOR (fixed):** `renameMachine` had zero coverage → two unit tests added
(trim + cache propagation; blank/unknown-id no-ops). `MockMachineRepository`
also fixed to treat a save matching a standard machine id as an override
(rename) instead of appending a duplicate id. Context-menu UI plumbing
coverage filed as follow-up #6.

Minors (fixed): hardcoded `spacing: 4` → `theme.spacing[0]`; 40pt thumbnail
justified in a comment. Minor (accepted): taller header region under
`-uiMock` is exercised by the existing UI suite rather than a dedicated
hittability assertion.

### Security / RLS attacker lens — FAIL → fixed

The lens stood up a real PostgreSQL 16 cluster, applied 0001→0023 verbatim,
ran the actual `ci-rls-smoke.sql` (green), then ran every attack as a real
`authenticated` role. **The shipped policy text is sound** — nothing lets one
user reach another's data. FAIL was for defenses that were undefended by the
gate, proven by mutation testing (CI green with the clause deleted while the
exploit works):

**BLOCKER (fixed):** the `own_machines` reference-ownership WITH CHECK clause
is load-bearing — without it, user A can `POST /machines` pinned to user B's
*private* exercise (row invisible to B under RLS), and the NO ACTION
`exercise_id` FK then blocks B's exercise delete and, via the `auth.users`
cascade, **B's account deletion — permanently**. The lens proved
`ci-rls-smoke.sql` passed with the clause deleted (the 0022 failure mode, one
iteration on). **Fix applied:** added two smoke assertions — A pinning a
machine to B's private exercise (INSERT) and re-pointing via UPDATE — both
`insufficient_privilege`, both fail with the clause removed. Corrected the
risk-report's false "covered both directions" claim.

**MAJOR (fixed):** nothing bound a machine tag to the set's exercise — a
machine defined for exercise X could tag a set logged for exercise Y (RLS
passes; only ownership was checked), silently skewing machine-scoped
history/seed math (the invisible-corruption class 0019 exists for). **Fix
applied:** composite `machines (id, exercise_id)` unique key + a
`session_sets (machine_id, exercise_id)` composite FK (0019's
`*_same_exercise` pattern; MATCH SIMPLE leaves untagged rows unchecked), plus
a smoke assertion that a cross-exercise tag is a `foreign_key_violation`.

**MAJOR (fixed):** 0023 was the first non-idempotent migration in the repo
(bare `create table`/`create policy`) — a hand-apply dying mid-file could
leave `machines` with no RLS, and a re-run aborted on line 1. **Fix
applied:** `create table if not exists`, `drop policy if exists` before
create, guarded constraint adds, and a header note claiming idempotency like
0016/0022 do.

**MAJOR (documentation, fixed):** the merge-before-apply window breaks *every*
session save (not just reads, as the risk report had it backwards). **Fix
applied:** corrected the risk report + PR body; no data loss (buffered +
quarantined).

**MAJOR (pre-existing, filed not fixed):** account deletion already fails on
`main` for a custom exercise used in a workout (0022's
`workout_exercises.exercise_id`); 0023 doesn't worsen it. Recorded in the
risk report + design-doc follow-up #8 for Leon to file (Linear write denied
this session).

**MINORs:** machine-id mutability is inert today but now noted in the
migration header (undefended+unasserted otherwise); archived machines' photos
leaked on-device → `deletePhoto` on archive added; photo size uncapped →
follow-up #7; smoke-test hygiene (ORDER BY, wrapped defaced-update) fixed.

Dead angles the lens verified and cleared: upsert hijack (raises, doesn't
hijack), UPDATE re-pointing user_id/exercise_id (both 42501), missing `to
authenticated` on `own_session_sets` (auth.uid() null for anon → matches
nothing; matches 0022 precedent), `own_session_sets` clause drift (byte-equal
to 0022 + the machine clause), machines cascade at account deletion (safe by
event ordering), photo path traversal (typed UUID, no string reaches the
path), lost-in-progress-session decode (tolerant `init(from:)`), offline
ghost-machine references (addMachine is server-confirmed-only, no sign-out
path).

## CI correlation

`build-test` on head `6572352` failed (runner logs unavailable at
check time — a known failure mode of the shared Mac runner). The panel's
predicted failure (`testMinusStepperDecrementsWeight`) is deterministic on
that head, consistent with the red check. The fixes above push a new head;
the next `build-test` run is the confirmation either way.

## Round 2 — outcome

All three lenses' blockers fixed on head `578c4f5`; `migration-checks` green
there (RLS smoke, incl. the two new mutation-tested assertions, passed in
CI). `build-test` on `578c4f5` then failed on a **single test-only compile
error** the panel's code-reading couldn't have caught without a compiler:
`MachineTaggingTests.model()` defaulted a parameter to
`MockMachineRepository()`, and a default-argument value is evaluated in a
nonisolated context while that mock is `@MainActor`. The app target compiled
clean — only the test helper. Fixed on `9b66cd5` (default to nil, coalesce in
the `@MainActor` body). No behavioral change; every call site unchanged.

Lesson logged: with no local Swift toolchain, the fresh-context + panel
code-reads verify logic and SQL (the SQL was even validated on a real PG16
cluster with mutation tests), but only CI's `build-test` is the compiler.
The two CI failures this run were both real, both fixed, both re-pushed —
no test was skipped or disabled to get green.
