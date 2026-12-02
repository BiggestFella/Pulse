## What and why

Pulse can now handle an occupied machine, a changed workout and a gap between training days without losing what the lifter actually performed.

- Add or switch gym machines from the active set, with optional notes and a local photo. The next target uses the selected exercise, variation, machine and load convention.
- Choose a swap for today or make it usual. Alternating positions use the last completed working set across workouts.
- Move an exercise later, add work, or finish early. Correct the original set from its receipt or from history. Quick logging supports rep deviations, exercise cues and separately recorded lengthened partials.
- Configure a rolling workout cycle. A preview leaves the order intact. The lifter decides whether a shortened workout advances it.
- Track direct sets per muscle against personal targets. Upper A stays first after missed days. The optional trial compares three modes and records an explicit decision and its reason. The field trial remains open.

## Linear

Closes BAK-345, closes BAK-346, closes BAK-347, closes BAK-348 and closes BAK-349.

The counting and trial interface for [BAK-350](https://linear.app/bakinglions/issue/BAK-350) are included. A real gym trial is needed to choose thresholds and a default.

## Spec and verification

[Product spec and trial recommendation](docs/superpowers/specs/2026-12-02-flexible-workouts-spec.md) · [Implementation plan](docs/superpowers/plans/2026-12-02-flexible-workouts-plan.md) · [Verification](.agent-loop/runs/20261202-flexible-workouts/verification.md)

XcodeGen generates the project. The simulator suite exercises the native UI. A disposable PostgreSQL 17 database ran all migrations, seed data and the repository’s two-account RLS smoke checks, including replaying a corrected set and changing a lasting exercise prescription.

The Supabase migrations and signed iPhone release are separate deployment steps.
