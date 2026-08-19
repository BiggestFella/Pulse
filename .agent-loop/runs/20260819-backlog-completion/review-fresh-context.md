# Fresh-context review — 20260819-backlog-completion

Two independent fresh-context reviews ran against `main...HEAD` before push,
in separate sessions with no implementation context.

## Review A — rubric (standards / spec / risk / test)

**Blocking: none in the code.** The single blocking finding was process state
at review time — required checks had not yet run against the BAK-311 head and
the deep-review panel hadn't run; both are executed after this report (see
`verification.md` and `deep-review-report.md`).

Clean axes, verified explicitly:
- Architecture: no Supabase from views/models; all data access via repository
  protocols wired in `RepositoryContainer`.
- Theme tokens: `check-design-tokens.sh` passes; `accent2`-on-accent rule
  respected (machine tag never sits on an accent fill).
- project.yml: correctly untouched (all new files under directory-globbed
  sources; nothing dual-compiled into PulseWidgets/PulseWatch).
- RLS: `own_machines` follows the 0016/0018/0022 conventions;
  `own_session_sets` carries 0022 verbatim + the machine clause; the missing
  `to authenticated` on `own_session_sets` matches 0022 precedent and is not
  an `anon` exposure (auth.uid() is NULL for anon and never matches).
  Omitting 0022's id-minting triggers on `machines` is sound (no curated
  tier / derivable id-space).
- Smoke coverage: machine isolation asserted both directions, including the
  new `session_sets.machine_id` WITH CHECK clause.

Advisories (dispositions):
1. UI-test date assertion could flake if a run straddles local midnight
   (compute-date-twice, the BAK-64 shape) → **fixed before push** (accepts
   the day either side).
2. No legacy-row decode coverage for `SessionSetReadRow.machineId` →
   **fixed before push** (RowMappingTests mirrors the `rir` cases, read +
   explicit-null write).
3. `machinePhotoStore` is an Environment-injected store written directly by
   `MachinePickerSheet`, a mild departure from View→Model→Repository
   (photos are on-device files, not backend data; documented in the design
   doc) → accepted, noted in the PR body.
4. BAK-310 tints alternate per *session*, so two same-day sessions get two
   tints (ticket wording "session/day" is ambiguous; ticket's goal statement
   is per-session) → accepted, noted in the PR body.
5. "Remove photo" flow has no UI test (Add/Replace can't be UI-tested —
   system PhotosPicker) → accepted; photo store logic unit-tested.

## Review B — compile plausibility (no local toolchain exists; CI is the only compiler)

**All categories confirmed clear** against the real codebase (not just the
diff hunks): double-optional `machineSelections` usage, Codable synthesis and
the hand-written tolerant snapshot decoder, actor isolation of the new
repository conformances, SwiftUI/PhotosUI API shapes, Supabase client API
usage vs sibling repositories, every `HistoryRepository` conformance
migrated, `RepositoryContainer` initialization completeness, migration 0023
SQL syntax, smoke-script impersonation-state consistency, and the cascade
test's independence from the new machine fixtures (fixtures deliberately
reference a curated exercise, never `smoke.a_exercise`).

One style nit (not a defect): `SupabaseMachineRepository` uses bare
`.select()` where siblings write `.select("*")` — functionally identical.
