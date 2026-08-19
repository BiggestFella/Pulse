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

### Security / RLS attacker lens — pending

Report to be appended when the lens completes; merge remains held on it.

## CI correlation

`build-test` on head `6572352` failed (runner logs unavailable at
check time — a known failure mode of the shared Mac runner). The panel's
predicted failure (`testMinusStepperDecrementsWeight`) is deterministic on
that head, consistent with the red check. The fixes above push a new head;
the next `build-test` run is the confirmation either way.

## Round 2

Pending: green `build-test` + `migration-checks` on the fixed head, plus the
security lens (and re-verification of its findings, if any).
