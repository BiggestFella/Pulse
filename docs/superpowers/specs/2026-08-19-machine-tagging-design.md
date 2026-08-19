# Machine tagging (BAK-311) — design decisions

> Authored under dev-loop autonomous mode: BAK-311's requirements come from the
> ticket; this doc records how its open questions were resolved so the
> decisions are reviewable (and reversible) after the fact.

## What it is

Same movement + same variation can be performed on different physical machines
whose weight stacks calibrate differently, so "50kg" only means something
within one machine. Users define **machines** per exercise (label + optional
photo), logged sets carry an optional **machine tag**, the tag is visible in
the in-workout History sheet, and progression suggestions derive from the
tagged machine's own history. The variation model is untouched — machine
identity is an orthogonal attribute.

## Resolved open questions

| Ticket question | Decision | Why |
|---|---|---|
| Where are machines defined — global library or per-exercise? | **Per-exercise, defined in the log-time picker sheet.** | The picker is where the need arises ("I'm on the other leg extension"), and one management surface keeps v1 small. A multi-station apparatus is re-created per exercise; acceptable duplication for a solo app. |
| Shared across exercises? | **No — strictly per-exercise.** | Keeps the picker unambiguous and the schema trivial (`machines.exercise_id`). |
| PR scoping: per-machine PRs vs annotation? | **PRs stay per-exercise (unchanged); the machine is surfaced in history rows, and *progression suggestions* are machine-scoped.** | Suggestion scoping is where mis-calibration actually bites (seeded weights); changing PR identity retroactively re-labels old celebrations. Per-machine PRs are a follow-up. |
| Photo capture flow? | **Attach/replace from the photo library (PhotosPicker) via the machine row's context menu, any time.** In-app camera capture is a follow-up (needs `NSCameraUsageDescription`, can't be exercised in CI). | |

## Surface scoping (BAK-310 and BAK-311 share this)

Per-set history lines exist in exactly one place: the **in-workout History
sheet** — the surface both tickets describe (BAK-310's example is consecutive
per-set lines from different days; BAK-311 wants the tag "against each
entry"). The other history surfaces already carry their own date treatment
and aggregate differently, so they are deliberately out of scope here:

- **History tab** (`WorkoutHistoryView`): one row per *session*, already
  dated and grouped by week — "alternating tint per session" is meaningless
  when every row is its own session.
- **Session Detail** (`SessionDetailView`): a single session, dated once in
  the header; its rows aggregate per *exercise* (a rep string), so a per-set
  machine tag doesn't fit the row shape. Machine visibility here is filed as
  a follow-up rather than silently squeezed in.
- **Exercise Detail** "LAST 4 SESSIONS": per-session summaries, already dated.

## Decisions beyond the ticket

- **Default tag = the machine the exercise was last logged on** (newest tagged
  set in history), else the only active machine, else untagged. Zero taps in
  the common case; an explicit "No machine" choice is stored and never
  overwritten by the default seeding.
- **Photos are on-device only** (`Application Support/MachinePhotos/<id>.jpg`).
  No Supabase Storage bucket in v1: the photo is a visual identification aid,
  and a storage bucket + `storage.objects` RLS is a whole new high-risk
  surface. Limitation: photos don't follow the account to a new device.
- **Archive, never delete** — history keeps resolving tags to names, same
  stance as exercises/variations (0022). Archiving the selected machine drops
  the slot to an explicit "no machine".
- **Swapping an exercise clears the slot's tag** and re-seeds from the
  swapped-in exercise's own machines/history.
- **A slot's tag is sticky across its sets** (like swaps) and survives
  background termination via the BAK-265 snapshot (tolerant decode: pre-update
  snapshots restore with no tags).
- **No server-side id-minting triggers** on `machines` (unlike 0022): there is
  no curated tier and no derivable id-space to squat; a cross-user id
  collision on upsert fails loudly under RLS. Rationale in `0023_machines.sql`.
- **Watch/widgets untouched**: watch-initiated logs inherit the phone slot's
  current tag; no machine UI on the watch in v1.

## Acceptance criteria

- Define a machine (name) from the picker sheet; attach/replace/remove a photo
  from its context menu; rename; archive.
- Logging stamps the slot's machine tag on the set (`session_sets.machine_id`).
- The chip defaults to the last-used machine with zero interaction.
- History sheet rows show the machine name of tagged sets (archived included).
- Suggestion/seed weight derive from the selected machine's history when it
  has any, else the full history.
- Cross-user isolation for `machines` and the `machine_id` reference enforced
  by RLS and covered in `scripts/ci-rls-smoke.sql`.

## Follow-ups to file

1. In-app camera capture for machine photos.
2. Machine photo cloud sync (Supabase Storage bucket + RLS).
3. Per-machine PR scoping (and PR badge annotation).
4. History filtering by machine (pills, like variations).
5. Machine visibility in Session Detail (per-exercise rows would need a
   per-set or dominant-machine treatment) and, if wanted, the History tab.
6. UI-level coverage for the picker sheet's context-menu actions (rename
   alert, archive) — model-level logic is unit-tested; the menu plumbing
   isn't.
7. Cap / downscale machine photos before writing them on-device — the picker
   currently stores the picked image bytes as-is (a large RAW is written
   verbatim), and the store is iCloud-backed by default.
8. (Separate ticket, pre-existing, not caused by machine tagging) Account
   deletion fails when a user's custom exercise is used in one of their
   workouts (`workout_exercises.exercise_id` NO ACTION + cascade-event
   ordering, from 0022). See the run's risk report.
