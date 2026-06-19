# Per-Exercise Tempo (Eccentric / Pause Prescription) — Spec

**Date:** 2026-06-19
**Status:** Draft (awaiting approval)
**Sequence:** medium — includes a schema migration

## Problem

Tempo dramatically changes a set. A 3-second eccentric ("negative") or a 3-second
pause forces less weight and/or fewer reps for the same perceived effort, and it's a
deliberate programming tool. Pulse currently has no way to prescribe it: an exercise
in a workout carries reps, RIR and set type, but nothing about *how fast* each rep
should be performed. Users who train with tempo have to keep it in their head, and
the logged weight looks like a regression when it's actually an intentional, slower
set.

## Goals

- Let the user attach an optional **tempo** to an exercise when building a workout
  (in the builder, alongside variation / superset / sets).
- Use standard 4-part tempo notation — **eccentric · pause-bottom · concentric ·
  pause-top** (e.g. `3-1-1-0`) — modelled as structured data, not free text.
- Persist it through the data layer (model + Supabase schema + repositories + mocks).
- Surface the prescribed tempo as a **read-only cue** during the live workout, and on
  the plan-side workout/exercise detail.

## Non-goals (v1)

- **Active tempo pacing** — a metronome / haptic that counts you through the
  eccentric and pause. High value, but a bigger build; captured in **Future work**.
- **Logging the *actual* tempo performed** per set (no `SessionSet` change). v1
  prescribes and displays; it does not record adherence.
- **Session-history surfacing.** Because tempo lives on the plan (not the logged
  set), showing it in History/Session Detail needs a denormalisation decision — see
  Future work. Plan-side display (workout/exercise detail) *is* in scope.
- **Per-set tempo.** Tempo is **per exercise** for v1 (it's how tempo is normally
  programmed and keeps the UI simple). Per-set override is a follow-up.
- Tempo-aware progressive-overload / e1RM comparisons (Future work).

## Decision: where tempo lives & how it's represented

**Granularity — per exercise.** Tempo attaches to `WorkoutExercise` (the
exercise-in-a-workout join, `WorkoutModels.swift:28`), *not* `SetSpec` (per set) and
*not* `Exercise` (the catalog definition — "Bench Press" is the same lift paused or
not; tempo is a prescription, not an identity). This mirrors how `variationID` and
`supersetGroup` already sit at the exercise level.

**Representation — typed `Tempo`, persisted as a canonical string.** A `Tempo` value
type holds four `Int` phases. The DB stores one nullable `tempo text` column with the
canonical `"E-PB-C-PT"` form (e.g. `"3-1-1-0"`). This gives validated, structured
data in Swift (and a path to time-under-tension math) without scattering four columns
across the schema, and fits Pulse's pattern of computing stats in Swift, not SQL.

**Notation order — eccentric first.** Position 1 = eccentric (lowering / the
"negative"), 2 = pause at the bottom/stretched position, 3 = concentric (lifting),
4 = pause at the top/contracted position. This is the most common coaching
convention. The user's two examples map cleanly: a *3s negative* = `3-0-1-0`, a *3s
pause* = `0-3-1-0` (or `2-3-1-0` for a controlled squat). A concentric of `0` renders
as `X` ("explosive / as fast as possible").

## Current state (grounded)

- `Pulse/Core/Models/WorkoutModels.swift:28` — `WorkoutExercise { exercise,
  variationID?, supersetGroup?, sets: [SetSpec] }`. No tempo field. `SetSpec:7`
  carries `reps`, `rir`, `type`.
- `Pulse/Features/Builders/` — `WorkoutBuilderModel` / `WorkoutBuilderView` host
  per-exercise config; `BuilderModels.swift` `BuilderExercise` mirrors
  `WorkoutExercise` (variationID, supersetGroup, sets). `SetEditorSheet` edits *sets*
  (per-set — not where per-exercise tempo goes).
- `Pulse/Features/ActiveWorkout/ActiveSetView.swift` — the live set card (target reps,
  set-type pill, rep schedule). Steps are built from the workout graph, so
  `WorkoutExercise.tempo` is available per step.
- `Pulse/Core/Data/Supabase/Rows/Rows.swift` + `WriteRows.swift` — read/write DTOs;
  `WorkoutGraphWriter` inserts the `workouts → workout_exercises → set_specs` cascade.
- `supabase/migrations/` — latest is `0010_workout_settings.sql`; `workout_exercises`
  defined in `0001_initial_schema.sql`. Precedent for an additive nullable column:
  `0006_session_set_rir.sql`.

## Design

### 1. Model — `Tempo` + `WorkoutExercise.tempo`

```swift
/// 4-part lifting tempo, seconds per phase. Order: eccentric · pauseBottom ·
/// concentric · pauseTop (e.g. "3-1-1-0"). concentric == 0 means explosive ("X").
struct Tempo: Codable, Equatable, Hashable {
    var eccentric: Int
    var pauseBottom: Int
    var concentric: Int
    var pauseTop: Int

    /// Canonical persisted form, e.g. "3-1-1-0".
    var canonical: String { "\(eccentric)-\(pauseBottom)-\(concentric)-\(pauseTop)" }
    /// Human cue, renders explosive concentric as "X", e.g. "3·1·X·0".
    var display: String { /* concentric 0 → "X", joined with "·" */ }
    /// Seconds of tension for one rep (future TUT/volume math).
    var perRepSeconds: Int { eccentric + pauseBottom + concentric + pauseTop }

    init?(canonical: String)   // parse "E-PB-C-PT"; nil on malformed input
    init(eccentric: Int, pauseBottom: Int, concentric: Int, pauseTop: Int)

    static let presets: [Tempo]   // e.g. 3-1-1-0, 3-0-1-0 (negative), 0-3-1-0 (paused)
}
```

Add `var tempo: Tempo? = nil` to `WorkoutExercise` and to `BuilderExercise`
(default `nil` → existing workouts and call sites compile unchanged; `nil` = no tempo
prescribed, behaviour identical to today).

### 2. Persistence

- New migration `supabase/migrations/0011_workout_exercise_tempo.sql`:
  `ALTER TABLE workout_exercises ADD COLUMN tempo text NULL;` (mirrors the
  `0006_session_set_rir.sql` additive-nullable precedent).
- Map `tempo` in the `workout_exercises` read row (`Rows.swift`) and write row
  (`WriteRows.swift` / `WorkoutGraphWriter`): domain `Tempo?` ⇄ `String?` via
  `Tempo.canonical` / `Tempo(canonical:)`. Malformed/`NULL` → `nil`.
- Thread the field through the `InMemory*` workout repository + any fixtures so they
  compile and round-trip.

### 3. Builder UI (capture — per exercise)

- A **tempo control at the exercise level** in the builder, sitting with the existing
  per-exercise affordances (variation / superset), *not* in `SetEditorSheet`.
- Tapping opens a small picker: **preset chips** (`3-1-1-0`, `3-0-1-0` negative,
  `0-3-1-0` paused, …) **+ a custom mode** with four small steppers (0–9s) labelled
  Eccentric / Pause / Concentric / Pause, plus a **"None"/clear** option.
- Default is **None** (no tempo). The exercise row shows a compact `TEMPO 3·1·1·0`
  chip when set, nothing when unset.
- All tokens from `Theme`; the cue label uses the Geist Mono uppercase style.

### 4. Live workout cue (display — read-only)

- `ActiveSetView` shows the prescribed tempo as a small read-only eyebrow/badge near
  the set-type pill, e.g. `TEMPO 3·1·X·0`, read from the step's `WorkoutExercise`.
- Exercises with no tempo render exactly as today (no badge, no layout shift). No
  change to `logSet(...)`; tempo is not captured on the logged set in v1.

### 5. Plan-side display

- Workout detail / exercise rows that already show sets×reps show the tempo chip when
  present, so the prescription is visible before starting.

## Future work (captured, out of scope for v1)

- **Active tempo pacing (metronome + haptics).** Pace the eccentric/pause during the
  set: audible cue (e.g. via headphones) and **Apple Watch haptics**. Reuse the
  existing `RestCueService` audio machinery (`2026-06-10-rest-timer-audio-spec.md`)
  and the Watch companion (`2026-06-10-apple-watch-companion-spec.md`). High user
  value — flagged during spec review.
- **Log actual tempo performed** on `SessionSet` (+ session-history surfacing). Needs
  a denormalisation decision so historical tempo is preserved if the plan changes.
- **Per-set tempo override** (e.g. only the last set paused).
- **Tempo-aware comparisons** — progressive-overload suggestions and e1RM/PR logic
  should not compare a paused/slow set's load against a touch-and-go set
  (`2026-06-10-progressive-overload-suggestions-spec.md`,
  `2026-06-10-one-rep-max-surfacing-spec.md`).

## Testing (acceptance criteria)

Unit:
1. `Tempo(canonical:)` round-trips: `"3-1-1-0"` ⇄ `Tempo(3,1,1,0)`; malformed input
   (`"3-1"`, `"a-b-c-d"`, empty) → `nil`.
2. `display` renders concentric `0` as `X` (`Tempo(3,1,0,0).display == "3·1·X·0"`);
   `perRepSeconds` sums the phases.
3. `WorkoutExercise` encodes/decodes with and without `tempo` (`nil` round-trips).

Persistence:
4. Save a workout whose exercise has a tempo via the workout writer (Supabase or
   in-memory), read it back — tempo preserved; legacy rows / `NULL` read as `nil`.

UI/acceptance:
5. Builder: set a tempo on an exercise via preset and via custom steppers; save and
   reopen — persisted. Clearing returns the exercise to no-tempo.
6. Live workout: the set card shows the prescribed tempo cue for that exercise's sets;
   an exercise with no tempo shows no cue and no layout change vs. today.
7. Plan-side: workout/exercise detail shows the tempo chip when set.

## Open questions

- **Notation order** — spec assumes eccentric-first (`E-PB-C-PT`). Confirm; some
  athletes read concentric-first. *Recommendation: eccentric-first, as documented.*
- **Explosive concentric** — store `0`, render `X`. *Recommendation: yes.*
- **Builder placement** — exercise header row vs. a per-exercise options sheet.
  *Recommendation: wherever variation/superset config already lives.*
- **Pull session-history surfacing into v1?** *Recommendation: no — keep v1 to
  prescribe + display; add logged tempo + history together later.*
