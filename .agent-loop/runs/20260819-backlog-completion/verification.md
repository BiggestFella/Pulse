# Verification — 20260819-backlog-completion (PR #84)

Environment note: this session runs on Linux with no Xcode, simulator, or
local Supabase stack, so the four required checks in `.agent-loop/checks.yml`
can only run in CI (`.github/workflows/ci.yml`: `build-test` on the
self-hosted Mac, `migration-checks` on ubuntu). Local verification was
limited to the checks that run anywhere, plus two independent fresh-context
reviews standing in for a local compile pass (see
`review-fresh-context.md`).

## Local (this machine)

| Check | Result |
|---|---|
| `scripts/check-migration-versions.sh` | ✅ `ok: migration version prefixes are unique.` |
| `scripts/check-design-tokens.sh` | ✅ `no hardcoded .font(.system(...)) in feature code.` |
| Compile-plausibility review (fresh context, full-tree symbol tracing) | ✅ no findings |
| Rubric review (standards/spec/risk/test) | ✅ no blocking code findings; 2 advisories fixed pre-push |

## CI (authoritative)

| Check | Head | Result |
|---|---|---|
| `migration-checks` (incl. `supabase db reset` over 0023 + machine RLS smoke) | BAK-310 head `0301818` | ✅ pass (3m) |
| `migration-checks` | final head (BAK-311 + review fixes) | ➜ recorded in the PR checks; must be green before merge |
| `build-test` (build + strict unit tests + UI tests ×3 retry) | final head | ➜ recorded in the PR checks; must be green before merge |

This file records the state at push time; the PR's check runs on the final
head are the authoritative record (linked from PR #84). Per
`done-criteria.md`, merge requires both jobs green on the final head plus the
deep-review panel (`deep-review-report.md`).

## New automated coverage added by this PR

- `HistorySheetGroupingTests` — section building, pill filtering, emptied
  sessions dropped, alternation slots, flat row offsets.
- `ActiveWorkoutRealAdaptersTests.testHistoryAdapterGroupsKeepSessionIdentityAndDropEmptiedSessions`
  — SessionHistory grouping + flat-view equivalence.
- `MachineTaggingTests` — last-used default, explicit no-machine, stamping,
  swap reset, archive fallout, machine-scoped history, snapshot round-trip +
  pre-BAK-311 snapshot decode.
- `InMemoryMachineRepositoryTests`, `MachinePhotoStoreTests`.
- `RowMappingTests` — machine_id read (present/absent) + explicit-null write.
- UI: `testMachineChipPickerAndHistoryTag`; date assertion added to the
  BAK-312 scroll test (midnight-tolerant).
