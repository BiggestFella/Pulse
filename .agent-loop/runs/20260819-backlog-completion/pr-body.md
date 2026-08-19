# PR #84 body (final)

## What & why

closes BAK-310, closes BAK-311, closes BAK-312

Completes the remaining Pulse backlog on one branch (session-designated).

**BAK-312 (incorporated).** The branch starts by merging PR #82's verified,
CI-green diff — the in-workout History sheet's set rows scroll instead of
overflowing the sheet. BAK-310 restyles exactly those rows, so this builds on
the fix rather than conflicting with it. **This PR supersedes #82** (close it
when this merges).

**BAK-310 — history dates + session colour-coding.** `HistoryRepository` now
vends `recentSetGroups` — one group per prior session, keeping the session
`id` + `startedAt` the old flat `recentSets` discarded at its `flatMap` (why
the sheet's rows read as an undated jumble). The flat view is derived in a
protocol extension, so progression suggestions and PR baselines see
byte-identical history. The sheet dates every row (`SessionDateLabel.row`,
moved to `Core/Workout`) and tints rows per visible session, alternating
`surface`/`surface2`. Row identifiers stay `history.set.<n>`, numbered
continuously, so the BAK-312 scroll test's addressing contract holds. Note:
tints alternate per *session*; two sessions on the same calendar day get two
tints (the ticket's stated goal is per-session grouping).

**BAK-311 — machine tagging.** Users define machines per exercise in the
log-time picker sheet (name + optional on-device photo), the active view's
machine chip defaults to the last-used machine (else the only one), logging
stamps `session_sets.machine_id`, history rows show the tag, and progression
suggestions/seed weights derive from the selected machine's own history when
it has any. Migration `0023` adds the user-owned `machines` table
(archive-only, 0016/0022-style reference-ownership RLS) and extends
`own_session_sets` so a set can only reference a machine its owner can see;
`ci-rls-smoke.sql` covers isolation both ways. Ticket's open questions
resolved and documented in
`docs/superpowers/specs/2026-08-19-machine-tagging-design.md` (per-exercise
machines, managed in the picker; PRs stay per-exercise; photos
library-picker + on-device only; camera/cloud-sync/per-machine-PRs/history
filtering filed as follow-ups).

## ⚠️ After merge: apply migration 0023 to the live project

`apply_supabase_migration` is an `always_confirm` outward action —
merge-first/apply-after, same as 0022 (PR #81). **Until
`supabase/migrations/0023_machines.sql` is applied, live session saves and
session reads will fail** (the write row always carries `machine_id`, and
reads select it). Additive and idempotent; safe to re-run.

## Spec / plan

BAK-310/312: the Linear tickets carry the acceptance criteria; implemented
directly. BAK-311: design decisions in
`docs/superpowers/specs/2026-08-19-machine-tagging-design.md`. Run artifacts:
`.agent-loop/runs/20260819-backlog-completion/` (verification, risk report,
fresh-context reviews, deep-review report).

## Checklist
- [x] Tests added/updated — grouping/adapter/machine/photo/row-mapping unit
  tests + machine-flow UI test + date assertion on the scroll test
  (midnight-tolerant). Required checks need macOS + a simulator, which this
  Linux session doesn't have — CI is the authoritative run.
- [x] No hardcoded colors/spacing (Theme tokens only) — `check-design-tokens.sh` passes
- [x] Data access goes through a repository — new `MachineRepository` seam;
  known deviation: machine *photos* are on-device files behind an
  Environment-injected `MachinePhotoStoring` (documented in the design doc)
- [x] `xcodegen generate` runs clean — all new files under directory-globbed
  sources; no `project.yml` change
