# Per-Exercise Tempo (Eccentric / Pause Prescription) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user prescribe an optional **tempo** on an exercise in the builder, modelled as a typed 4-part value (`eccentric · pauseBottom · concentric · pauseTop`, e.g. `3-1-1-0`), persist it through every layer (model → SQL → Supabase rows + graph writer → InMemory mocks) as a single canonical `text` column, and surface it as a **read-only cue** during the live workout and on plan-side workout/exercise detail. No tempo prescribed (`nil`) behaves exactly like today; legacy rows / malformed strings read as `nil`.

**Architecture:** SwiftUI iOS 17+, MVVM + `@Observable`. `Tempo` is a pure value type in `Pulse/Core/Models/Tempo.swift`; it attaches to `WorkoutExercise` (the exercise-in-a-workout join) — **not** `SetSpec` (per set) and **not** the catalog `Exercise` (tempo is a prescription, not an identity), mirroring where `variationID` / `supersetGroup` already live. All data access goes through repositories in `Pulse/Core/Data` (views/models never touch Supabase). The DB stores one nullable `workout_exercises.tempo text` column holding the canonical `"E-PB-C-PT"` string; the domain ⇄ string conversion lives in the Supabase row DTOs via `Tempo.canonical` / `Tempo(canonical:)`. Design system: `Theme` tokens only; tempo cue labels use the Geist Mono uppercase style.

**Tech Stack:** Swift 5.9+, SwiftUI, Swift Concurrency, XCTest (`PulseTests`) + XCUITest (`PulseUITests`), XcodeGen project, Supabase (Postgres + RLS).

**Spec:** `docs/superpowers/specs/2026-06-19-exercise-tempo-spec.md` · **Linear:** [BAK-69](https://linear.app/bakinglions/issue/BAK-69/per-exercise-tempo-eccentric-pause-prescription)

**Test gate (CI):** `.github/workflows/ci.yml` runs `xcodebuild ... clean test` over the **full** suite (`PulseTests` + `PulseUITests`) against a **dynamically-selected** simulator (`-destination "platform=iOS Simulator,id=$DEVICE_ID"`, first available iPhone, with `-retry-tests-on-failure`). The explicit `name=iPhone 16` in the commands below is a local-dev convenience — match whatever simulator you have installed.

---

## Decisions locked (from the spec's Open Questions)

- **Notation order:** eccentric-first — `E-PB-C-PT`. Position 1 = eccentric (lowering), 2 = pause bottom/stretched, 3 = concentric (lifting), 4 = pause top/contracted.
- **Explosive concentric:** stored as `0`, rendered as `X` (e.g. `3·1·X·0`).
- **Granularity:** per **exercise** (`WorkoutExercise.tempo`), not per set. Per-set override is a follow-up.
- **Builder placement:** the exercise-level section of `SetEditorSheet` (where the per-exercise variation picker already lives), **not** the per-set rows.
- **Session-history surfacing:** out of scope for v1 (no `SessionSet` change). v1 prescribes + displays only.

---

## File structure

```
Pulse/
  Core/
    Models/
      Tempo.swift                       (NEW — Tempo value type: parse/canonical/display/presets)
      WorkoutModels.swift               (MODIFY — add `var tempo: Tempo? = nil` to WorkoutExercise)
    Data/
      Mock/
        SampleData.swift                (MODIFY — `we(tempo:)` param; seed one sample tempo for UI/mock)
        InMemoryWorkoutRepository.swift (no change — stores Workout by value; tempo rides along)
      Supabase/
        Rows/
          Rows.swift                    (MODIFY — WorkoutExerciseRow.tempo: String? → Tempo? in toModel())
          WriteRows.swift               (MODIFY — WorkoutExerciseWriteRow.tempo + WorkoutGraphWriter)
  Features/
    Builders/
      BuilderModels.swift               (MODIFY — BuilderExercise.tempo; BuilderSampleData)
      WorkoutBuilderModel.swift         (MODIFY — load/addExercises/makeDraft thread tempo; add updateTempo)
      SetEditorSheet.swift              (MODIFY — per-exercise tempo row, presents the picker)
      TempoPickerSheet.swift            (NEW — presets + custom steppers + clear)
      WorkoutBuilderView.swift          (MODIFY — read-only TEMPO chip on the exercise row)
    ActiveWorkout/
      ActiveSetView.swift               (MODIFY — read-only tempo cue in the set-card eyebrow)
    Library/
      WorkoutDetailModel.swift          (MODIFY — WorkoutDetailRow.tempo + row(_:))
      WorkoutDetailView.swift           (MODIFY — render the tempo chip on the row)

PulseTests/
  Core/Models/
    TempoTests.swift                    (NEW — parse round-trip, display X, perRepSeconds, presets)
  WorkoutModelsTests.swift              (MODIFY — WorkoutExercise Codable with/without tempo)
  Core/Data/
    WorkoutTempoPersistenceTests.swift  (NEW — InMemory save→fetch round-trip; legacy nil)
  Features/Builders/
    WorkoutBuilderModelTests.swift      (MODIFY — updateTempo + makeDraft carries tempo)
  Features/Library/
    WorkoutDetailModelTests.swift       (MODIFY or NEW — row exposes tempo when set)

PulseUITests/
  BuildersTests.swift                   (MODIFY — set a tempo via the picker; persists on reopen)
  ActiveWorkoutFlowTests.swift          (MODIFY — live set card shows the tempo cue)

supabase/
  migrations/
    0012_workout_exercise_tempo.sql     (NEW — ALTER TABLE workout_exercises ADD COLUMN tempo text)
```

**Migration numbering (verified on this branch):** highest committed migration is `0011_shoulder_press_smith_variation.sql` (it landed on `main` with the spec merge — the spec's draft said `0011`, which is now taken). This new migration is therefore **`0012_workout_exercise_tempo.sql`**.
> ⚠️ **Dependency note:** if another branch lands a migration ≥ `0012` before this merges, renumber this file to one past the highest committed prefix and rebase. The `ALTER TABLE workout_exercises ADD COLUMN tempo` body is order-independent, so only the filename prefix changes.

---

## Task 1 — `Tempo` value type (pure, fully unit-tested)

The whole "what is a tempo" surface — parsing, canonical/display rendering, presets — is pure and lives in one file with no I/O. Build it first and test it exhaustively; every later layer just stores/forwards a `Tempo?`.

**Files:** `Pulse/Core/Models/Tempo.swift` (NEW), `PulseTests/Core/Models/TempoTests.swift` (NEW)

- [ ] Write the failing tests first in `PulseTests/Core/Models/TempoTests.swift`:

```swift
import XCTest
@testable import Pulse

final class TempoTests: XCTestCase {
    func testCanonicalRoundTrips() {
        let t = Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0)
        XCTAssertEqual(t.canonical, "3-1-1-0")
        XCTAssertEqual(Tempo(canonical: "3-1-1-0"), t)
    }

    func testParseRejectsMalformedInput() {
        XCTAssertNil(Tempo(canonical: "3-1"))        // too few parts
        XCTAssertNil(Tempo(canonical: "3-1-1-0-2"))  // too many parts
        XCTAssertNil(Tempo(canonical: "a-b-c-d"))    // non-numeric
        XCTAssertNil(Tempo(canonical: ""))           // empty
        XCTAssertNil(Tempo(canonical: "3--1-0"))     // empty middle part
        XCTAssertNil(Tempo(canonical: "-1-1-1-0"))   // negative
    }

    func testDisplayRendersExplosiveConcentricAsX() {
        XCTAssertEqual(Tempo(eccentric: 3, pauseBottom: 1, concentric: 0, pauseTop: 0).display, "3·1·X·0")
        XCTAssertEqual(Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0).display, "3·1·1·0")
    }

    func testPerRepSecondsSumsPhases() {
        XCTAssertEqual(Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0).perRepSeconds, 5)
    }

    func testPresetsAreValidAndCanonicalParseBack() {
        XCTAssertFalse(Tempo.presets.isEmpty)
        for preset in Tempo.presets {
            XCTAssertEqual(Tempo(canonical: preset.canonical), preset)
        }
    }
}
```

- [ ] Run (expected **FAIL** — `Tempo` doesn't exist):
  `xcodegen generate && xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests/TempoTests 2>&1 | tail -15`
- [ ] Implement `Pulse/Core/Models/Tempo.swift` in full:

```swift
import Foundation

/// A 4-part lifting tempo, seconds per phase, in the standard coaching order:
/// **eccentric · pauseBottom · concentric · pauseTop** (e.g. "3-1-1-0").
/// A `concentric` of 0 means "explosive / as fast as possible" and renders as `X`.
///
/// Lives on a `WorkoutExercise` — a prescription (per exercise), not per set and not
/// on the catalog `Exercise`. Persisted as the canonical `"E-PB-C-PT"` string in a
/// single nullable `workout_exercises.tempo` column; `nil` == no tempo prescribed.
struct Tempo: Codable, Equatable, Hashable {
    var eccentric: Int
    var pauseBottom: Int
    var concentric: Int
    var pauseTop: Int

    init(eccentric: Int, pauseBottom: Int, concentric: Int, pauseTop: Int) {
        self.eccentric = eccentric
        self.pauseBottom = pauseBottom
        self.concentric = concentric
        self.pauseTop = pauseTop
    }

    /// Parse the canonical `"E-PB-C-PT"` form. `nil` on anything malformed: wrong part
    /// count, non-integer or negative parts. Lenient on surrounding whitespace only.
    init?(canonical: String) {
        let parts = canonical
            .trimmingCharacters(in: .whitespaces)
            .split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let ints = parts.map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard ints.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        self.init(eccentric: ints[0]!, pauseBottom: ints[1]!,
                  concentric: ints[2]!, pauseTop: ints[3]!)
    }

    /// Canonical persisted form, e.g. "3-1-1-0".
    var canonical: String { "\(eccentric)-\(pauseBottom)-\(concentric)-\(pauseTop)" }

    /// Human cue; explosive concentric (0) renders as "X", phases joined with "·".
    /// e.g. Tempo(3,1,0,0).display == "3·1·X·0".
    var display: String {
        let c = concentric == 0 ? "X" : String(concentric)
        return "\(eccentric)·\(pauseBottom)·\(c)·\(pauseTop)"
    }

    /// Seconds of tension for one rep (future time-under-tension / volume math).
    var perRepSeconds: Int { eccentric + pauseBottom + concentric + pauseTop }

    /// Common prescriptions surfaced as builder preset chips (spec examples).
    static let presets: [Tempo] = [
        Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0),  // controlled
        Tempo(eccentric: 3, pauseBottom: 0, concentric: 1, pauseTop: 0),  // 3s negative
        Tempo(eccentric: 0, pauseBottom: 3, concentric: 1, pauseTop: 0),  // 3s pause
    ]
}
```

- [ ] Run (expected **PASS**): same `-only-testing:PulseTests/TempoTests` command.
- [ ] Commit:
  `git add Pulse/Core/Models/Tempo.swift PulseTests/Core/Models/TempoTests.swift project.yml && git commit -m "feat(models): Tempo value type — parse/canonical/display/presets [BAK-69]"`

---

## Task 2 — `WorkoutExercise.tempo` (model field + Codable round-trip)

Attach the optional tempo to the exercise-in-a-workout join. Optional + defaulted (`= nil`) means every existing `WorkoutExercise(...)` call site keeps compiling and `nil` = "no tempo", behaviour identical to today.

**Files:** `Pulse/Core/Models/WorkoutModels.swift`, `PulseTests/WorkoutModelsTests.swift`

- [ ] Add a failing test to `PulseTests/WorkoutModelsTests.swift` proving `tempo` round-trips present and absent (use an existing sample exercise helper rather than hand-building `Exercise` — **verify the helper name during build**, e.g. `SampleData.byName("Bench Press")` or a fixture):

```swift
func testWorkoutExerciseCodableRoundTripWithTempo() throws {
    let ex = SampleData.byName("Bench Press")   // verify helper/fixture name during build
    let original = WorkoutExercise(
        exercise: ex, variationID: nil, supersetGroup: nil,
        tempo: Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0),
        sets: [SetSpec(reps: 8, rir: 2, type: .working)])
    let decoded = try JSONDecoder().decode(
        WorkoutExercise.self, from: try JSONEncoder().encode(original))
    XCTAssertEqual(decoded, original)
    XCTAssertEqual(decoded.tempo?.canonical, "3-1-1-0")
}

func testWorkoutExerciseCodableRoundTripWithoutTempo() throws {
    let ex = SampleData.byName("Bench Press")
    let original = WorkoutExercise(
        exercise: ex, variationID: nil, supersetGroup: nil,
        sets: [SetSpec(reps: 8, rir: 2, type: .working)])   // no tempo: argument
    let decoded = try JSONDecoder().decode(
        WorkoutExercise.self, from: try JSONEncoder().encode(original))
    XCTAssertNil(decoded.tempo)
    XCTAssertEqual(decoded, original)
}
```

- [ ] Run (expected **FAIL** — `WorkoutExercise` has no `tempo`):
  `xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests/WorkoutModelsTests 2>&1 | tail -15`
- [ ] Minimal impl — add the field to `WorkoutExercise` in `WorkoutModels.swift` (after `supersetGroup`, before `sets`):

```swift
struct WorkoutExercise: Codable, Equatable, Identifiable {
    var id = UUID()
    var exercise: Exercise
    var variationID: Variation.ID?
    var supersetGroup: String?   // shared tag groups superset members
    /// Optional per-exercise tempo prescription. `nil` = none (behaves as today).
    var tempo: Tempo? = nil
    var sets: [SetSpec]
}
```

> Placement note: `tempo` has a default, so the synthesized memberwise init lets every existing labelled call site omit it and still compile, regardless of position. Synthesized `Codable` round-trips `nil` correctly (missing/null → `nil`) — no custom `CodingKeys` needed.

- [ ] Run (expected **PASS**): same command.
- [ ] Commit:
  `git add Pulse/Core/Models/WorkoutModels.swift PulseTests/WorkoutModelsTests.swift && git commit -m "feat(models): add optional Tempo to WorkoutExercise [BAK-69]"`

---

## Task 3 — Persistence: migration `0012` + Supabase row mapping + InMemory round-trip

Add the nullable `text` column and thread it through the read DTO, write DTO, and the workout graph writer, converting `Tempo? ⇄ String?` at the boundary via `Tempo.canonical` / `Tempo(canonical:)` (the parser is already tested in Task 1, so the mapping is a thin delegate). An InMemory save→fetch test pins the domain round-trip; the real Postgres string round-trip is the manual/integration check.

**Files:** `supabase/migrations/0012_workout_exercise_tempo.sql` (NEW), `Pulse/Core/Data/Supabase/Rows/Rows.swift`, `Pulse/Core/Data/Supabase/Rows/WriteRows.swift`, `PulseTests/Core/Data/WorkoutTempoPersistenceTests.swift` (NEW)

- [ ] Add the failing InMemory round-trip test in `PulseTests/Core/Data/WorkoutTempoPersistenceTests.swift` (mirror the `InMemoryWorkoutRepository` + `MockStore` pattern used by existing repo tests — **verify `MockStore(seeded:)` / `saveWorkout` / `fetchWorkout` signatures during build**):

```swift
import XCTest
@testable import Pulse

@MainActor
final class WorkoutTempoPersistenceTests: XCTestCase {
    func testTempoRoundTripsThroughInMemoryRepo() async throws {
        let store = MockStore(seeded: false)
        let repo = InMemoryWorkoutRepository(store: store)
        var w = Workout(name: "Tempo day", order: 0, exercises: [], targets: [])
        w.exercises = [WorkoutExercise(
            exercise: SampleData.byName("Bench Press"),
            variationID: nil, supersetGroup: nil,
            tempo: Tempo(eccentric: 3, pauseBottom: 0, concentric: 1, pauseTop: 0),
            sets: [SetSpec(reps: 5, rir: 2, type: .working)])]
        _ = try await repo.saveWorkout(w)

        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(fetched?.exercises.first?.tempo?.canonical, "3-0-1-0")
    }

    func testLegacyExerciseWithoutTempoReadsBackAsNil() async throws {
        let store = MockStore(seeded: false)
        let repo = InMemoryWorkoutRepository(store: store)
        var w = Workout(name: "Plain", order: 0, exercises: [], targets: [])
        w.exercises = [WorkoutExercise(
            exercise: SampleData.byName("Bench Press"),
            variationID: nil, supersetGroup: nil,
            sets: [SetSpec(reps: 10, rir: 2, type: .working)])]   // no tempo
        _ = try await repo.saveWorkout(w)
        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertNil(fetched?.exercises.first?.tempo)
    }
}
```

- [ ] Run (expected **PASS** once Task 2 landed — InMemory stores the `Workout` by value, so `tempo` rides along). The point is to pin the contract so a future refactor can't silently drop it:
  `xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests/WorkoutTempoPersistenceTests 2>&1 | tail -15`
- [ ] Create `supabase/migrations/0012_workout_exercise_tempo.sql`:

```sql
-- BAK-69: optional per-exercise tempo prescription.
-- One nullable text column holds the canonical "E-PB-C-PT" form (e.g. "3-1-1-0").
-- NULL = no tempo prescribed. Mirrors WorkoutExercise.tempo: Tempo? in
-- Pulse/Core/Models/WorkoutModels.swift; the Swift row DTO converts the string
-- to/from Tempo via Tempo.canonical / Tempo(canonical:). Additive-nullable, so
-- legacy rows read back as nil. (Mirrors the 0004_session_sets_variation pattern.)
alter table workout_exercises add column tempo text;

comment on column workout_exercises.tempo is
  'Canonical 4-part tempo "E-PB-C-PT" (e.g. 3-1-1-0); NULL = no tempo. Maps to WorkoutExercise.tempo.';
```

- [ ] Thread the **read** DTO. In `Rows.swift`, `WorkoutExerciseRow` gains a `tempo` column and maps it in `toModel()` (delegating parse to `Tempo(canonical:)`, so a malformed/NULL string → `nil`):

```swift
struct WorkoutExerciseRow: Codable {
    let id: UUID
    let exerciseId: UUID
    let variationId: UUID?
    let supersetGroup: String?
    let tempo: String?              // NEW — canonical "E-PB-C-PT" or NULL
    let order: Int
    let exercises: ExerciseRow?
    let setSpecs: [SetSpecRow]?

    func toModel() -> WorkoutExercise? {
        guard let exercise = exercises?.toModel() else { return nil }
        return WorkoutExercise(
            id: id, exercise: exercise, variationID: variationId,
            supersetGroup: supersetGroup,
            tempo: tempo.flatMap(Tempo.init(canonical:)),   // NEW — malformed/NULL → nil
            sets: (setSpecs ?? []).sorted { $0.order < $1.order }.map { $0.toModel() })
    }
}
```

- [ ] Thread the **write** DTO + graph writer. In `WriteRows.swift`, `WorkoutExerciseWriteRow` carries the column (explicit-null when nil), and `WorkoutGraphWriter` passes `we.tempo?.canonical`:

```swift
struct WorkoutExerciseWriteRow: Encodable {
    let id: UUID
    let workoutId: UUID
    let exerciseId: UUID
    let variationId: UUID?
    let supersetGroup: String?
    let tempo: String?              // NEW
    let order: Int

    enum CodingKeys: String, CodingKey {
        case id, workoutId, exerciseId, variationId, supersetGroup, tempo, order
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(workoutId, forKey: .workoutId)
        try c.encode(exerciseId, forKey: .exerciseId)
        try c.encode(variationId, forKey: .variationId)
        try c.encode(supersetGroup, forKey: .supersetGroup)
        try c.encode(tempo, forKey: .tempo)               // NEW — null when nil
        try c.encode(order, forKey: .order)
    }
}
```

In `WorkoutGraphWriter` (the `workouts → workout_exercises → set_specs` insert cascade), pass the canonical string when constructing the row:

```swift
exerciseRows.append(WorkoutExerciseWriteRow(
    id: we.id, workoutId: workout.id, exerciseId: we.exercise.id,
    variationId: we.variationID, supersetGroup: we.supersetGroup,
    tempo: we.tempo?.canonical, order: exIndex))           // NEW — Tempo → String
```

- [ ] Seed one sample tempo so the live-cue (Task 5) and plan-side chip (Task 6) have something to show in `-uiMock` and previews. In `Pulse/Core/Data/Mock/SampleData.swift`, give the `we(...)` helper an optional `tempo:` param and tag one exercise:

```swift
private static func we(_ name: String, superset: String? = nil,
                       tempo: Tempo? = nil, sets: [SetSpec]) -> WorkoutExercise {
    let exercise = byName(name)
    return WorkoutExercise(exercise: exercise,
                           variationID: exercise.defaultVariationID,
                           supersetGroup: superset, tempo: tempo, sets: sets)
}
```

Then add `tempo: Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0)` to **one** sample exercise's `we(...)` call (e.g. the first Bench Press), leaving the rest unset so tagged + untagged coexist. (All other `we(...)` calls compile unchanged — `tempo` defaults to `nil`.)

- [ ] Run the full suite — confirm nothing regressed and the round-trip holds:
  `xcodegen generate && xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests 2>&1 | tail -20`
- [ ] Commit:
  `git add supabase/migrations/0012_workout_exercise_tempo.sql Pulse/Core/Data/Supabase/Rows/Rows.swift Pulse/Core/Data/Supabase/Rows/WriteRows.swift Pulse/Core/Data/Mock/SampleData.swift PulseTests/Core/Data/WorkoutTempoPersistenceTests.swift project.yml && git commit -m "feat(data): workout_exercises.tempo (0012) + row mapping + InMemory round-trip [BAK-69]"`

---

## Task 4 — Builder capture: `BuilderExercise.tempo` + model threading + picker UI

Thread tempo through the builder's draft state and add the capture UI: a per-exercise tempo row in `SetEditorSheet` (alongside the variation picker) that presents a `TempoPickerSheet` (preset chips + custom steppers + clear). A read-only `TEMPO …` chip shows on the builder's exercise row when set.

**Files:** `Pulse/Features/Builders/BuilderModels.swift`, `Pulse/Features/Builders/WorkoutBuilderModel.swift`, `Pulse/Features/Builders/SetEditorSheet.swift`, `Pulse/Features/Builders/TempoPickerSheet.swift` (NEW), `Pulse/Features/Builders/WorkoutBuilderView.swift`, `PulseTests/Features/Builders/WorkoutBuilderModelTests.swift`

### 4a — Builder state (model, test-first)

- [ ] Add failing model tests to `PulseTests/Features/Builders/WorkoutBuilderModelTests.swift` (match the file's existing model-construction helper):

```swift
func testUpdateTempoMutatesItem() {
    let model = makeModel()                 // existing test helper
    model.addExercises([SamplePicked.benchPress])   // or the file's existing add helper
    let id = model.items[0].id
    model.updateTempo(itemID: id, tempo: Tempo(eccentric: 2, pauseBottom: 0, concentric: 2, pauseTop: 0))
    XCTAssertEqual(model.items[0].tempo?.canonical, "2-0-2-0")
    model.updateTempo(itemID: id, tempo: nil)        // clear
    XCTAssertNil(model.items[0].tempo)
}

func testMakeDraftCarriesTempo() {
    let model = makeModel()
    model.addExercises([SamplePicked.benchPress])
    model.updateTempo(itemID: model.items[0].id,
                      tempo: Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0))
    XCTAssertEqual(model.makeDraft().exercises.first?.tempo?.canonical, "3-1-1-0")
}
```

- [ ] Run (expected **FAIL** — no `tempo` on `BuilderExercise`, no `updateTempo`):
  `xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests/WorkoutBuilderModelTests 2>&1 | tail -15`
- [ ] In `BuilderModels.swift`, add `var tempo: Tempo? = nil` to `BuilderExercise` (after `supersetGroup`). If `BuilderExercise` has an **explicit** initializer, add a defaulted `tempo` param; if it relies on the synthesized memberwise init, no init change is needed. Update `BuilderSampleData` constructors only if they're positional (labelled calls compile unchanged).
- [ ] In `WorkoutBuilderModel.swift`, thread tempo through the round-trip and add the intent:
  - `load()` — hydrate from the persisted workout: `BuilderExercise(exercise: $0.exercise, variationID: $0.variationID, supersetGroup: $0.supersetGroup, tempo: $0.tempo, sets: $0.sets)`.
  - `makeDraft()` — project back: `WorkoutExercise(exercise: $0.exercise, variationID: $0.variationID, supersetGroup: $0.supersetGroup, tempo: $0.tempo, sets: $0.sets)`.
  - `replaceExercise(...)` — leave `tempo` untouched (preserved like `sets`/`supersetGroup`); add a one-line comment.
  - Add the intent method (near `updateVariation`):

```swift
func updateTempo(itemID: BuilderExercise.ID, tempo: Tempo?) {
    guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
    items[i].tempo = tempo
}
```

- [ ] Run (expected **PASS**): same `-only-testing:PulseTests/WorkoutBuilderModelTests`.

### 4b — Picker UI

- [ ] Create `Pulse/Features/Builders/TempoPickerSheet.swift` — preset chips + a custom mode (four 0–9 steppers) + a clear action. `Theme` tokens only; eyebrow/labels in Geist Mono. **Verify `SheetChrome`/`StatLabel`/`PillChip` signatures during build** (see `BottomSheet.swift` and the existing builder sheets):

```swift
import SwiftUI

/// Per-exercise tempo picker: tap a preset, or build a custom 4-part tempo with
/// steppers, or clear it. Display-only persistence happens via `onPick` (the
/// builder model's `updateTempo`). Order: eccentric · pauseBottom · concentric · pauseTop.
struct TempoPickerSheet: View {
    let initial: Tempo?
    let onPick: (Tempo?) -> Void
    @Environment(Theme.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Tempo

    init(initial: Tempo?, onPick: @escaping (Tempo?) -> Void) {
        self.initial = initial
        self.onPick = onPick
        _draft = State(initialValue: initial ?? Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0))
    }

    var body: some View {
        SheetChrome(eyebrow: "TEMPO", title: "Set tempo.", onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: theme.spacing[4]) {
                StatLabel("PRESETS")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: theme.spacing[1]) {
                        ForEach(Tempo.presets, id: \.canonical) { preset in
                            Button { draft = preset } label: {
                                Text(preset.display)
                                    .font(.system(.subheadline, design: .monospaced))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("tempo.preset.\(preset.canonical)")
                            // selected style when draft == preset, Theme tokens only
                        }
                    }
                }
                StatLabel("CUSTOM")
                HStack(spacing: theme.spacing[2]) {
                    stepper("ECC", value: $draft.eccentric)
                    stepper("PAUSE", value: $draft.pauseBottom)
                    stepper("CONC", value: $draft.concentric)   // 0 == X (explosive)
                    stepper("PAUSE", value: $draft.pauseTop)
                }
                Text("Concentric 0 = explosive (X). Order: eccentric · pause · concentric · pause.")
                    .font(.system(size: 12)).foregroundStyle(theme.inkSoft)

                HStack {
                    Button("Clear tempo") { onPick(nil); dismiss() }
                        .accessibilityIdentifier("tempo.clear")
                    Spacer()
                    Button("Save") { onPick(draft); dismiss() }
                        .accessibilityIdentifier("tempo.save")
                }
            }
        }
    }

    private func stepper(_ label: String, value: Binding<Int>) -> some View {
        VStack(spacing: 4) {
            StatLabel(label)
            Stepper(value: value, in: 0...9) {
                Text("\(value.wrappedValue)").font(.system(.title3, design: .monospaced))
            }
            .labelsHidden()
        }
        .accessibilityIdentifier("tempo.stepper.\(label)")
    }
}
```

- [ ] In `SetEditorSheet.swift`, add a per-exercise **tempo row** in the exercise-level section (right after the variation picker, above the per-set table header). It shows the current value (`item.tempo?.display ?? "None"`) and presents the picker:

```swift
// state in SetEditorSheet
@State private var showTempoPicker = false

// in content(_:), after variationPicker(item):
Button { showTempoPicker = true } label: {
    HStack {
        StatLabel("TEMPO")
        Spacer()
        Text(item.tempo?.display ?? "None")
            .font(.system(.subheadline, design: .monospaced))
            .foregroundStyle(item.tempo == nil ? theme.inkSoft : theme.ink)
    }
}
.buttonStyle(.plain)
.accessibilityIdentifier("set-editor-tempo")
.sheet(isPresented: $showTempoPicker) {
    TempoPickerSheet(initial: item.tempo) { model.updateTempo(itemID: item.id, tempo: $0) }
        .environment(theme).presentationDetents([.medium])
}
```

- [ ] In `WorkoutBuilderView.swift`, show a compact read-only `TEMPO …` chip on the exercise row when `item.tempo != nil` (next to the sets/superset summary; Geist Mono, Theme tokens). No chip when unset (no layout shift).
- [ ] Add a builder UI acceptance test to `PulseUITests/BuildersTests.swift` (match the file's existing create→add→edit flow + identifiers):

```swift
func testSetTempoViaPickerPersists() {
    let app = launch()
    // open the workout builder, add an exercise, open the set editor (existing helpers)
    app.buttons["set-editor-tempo"].tap()
    app.buttons["tempo.preset.3-1-1-0"].tap()
    app.buttons["tempo.save"].tap()
    // the set-editor tempo row now reads the chosen tempo
    XCTAssertTrue(app.staticTexts["3·1·1·0"].waitForExistence(timeout: 5))
}
```

- [ ] Generate + run the affected suites:
  `xcodegen generate && xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests/WorkoutBuilderModelTests -only-testing:PulseUITests/BuildersTests 2>&1 | tail -25`
- [ ] Commit:
  `git add Pulse/Features/Builders/BuilderModels.swift Pulse/Features/Builders/WorkoutBuilderModel.swift Pulse/Features/Builders/SetEditorSheet.swift Pulse/Features/Builders/TempoPickerSheet.swift Pulse/Features/Builders/WorkoutBuilderView.swift PulseTests/Features/Builders/WorkoutBuilderModelTests.swift PulseUITests/BuildersTests.swift project.yml && git commit -m "feat(builder): per-exercise tempo capture (preset/custom picker) [BAK-69]"`

---

## Task 5 — Live workout cue (read-only)

Surface the prescribed tempo as a read-only cue on the live set card, read from the current step's `WorkoutExercise`. Exercises with no tempo render exactly as today (no badge, no layout shift). No change to the log path — tempo is not captured on the logged set in v1.

**Files:** `Pulse/Features/ActiveWorkout/ActiveSetView.swift`, `PulseUITests/ActiveWorkoutFlowTests.swift`

- [ ] In `ActiveSetView.swift`, fold the tempo into the set-card eyebrow (the read-only line that already shows muscle group · superset label · swapped). The view already exposes the current `WorkoutExercise` (e.g. `private var exercise: WorkoutExercise { model.workout.exercises[exIdx] }`):

```swift
private var eyebrowText: String {
    var s = exercise.exercise.muscleGroup.uppercased()
    if let label = step.ssLabel(in: model.workout) { s += " · \(label)" }
    if let tempo = exercise.tempo { s += " · TEMPO \(tempo.display)" }
    if model.isSwapped(exIdx) { s += " · SWAPPED" }
    return s
}
```

> If a distinct styled badge is preferred over appending to the eyebrow string, add a small `TEMPO 3·1·X·0` capsule near the set-type pill instead — either way it's read-only and uses Theme + Geist Mono. Keep it inline (DRY) for v1.

- [ ] Add/extend a UI assertion in `PulseUITests/ActiveWorkoutFlowTests.swift`. With the Task 3 sample seed (one exercise tagged `3-1-1-0`), start that workout and assert the cue appears; an untagged exercise shows no `TEMPO` text. (Match the file's existing launch/start helpers and the eyebrow's accessibility identifier — **verify the identifier during build**; add one to the eyebrow `Text` if absent, e.g. `active.eyebrow`.)

```swift
func testLiveSetCardShowsTempoCueWhenPrescribed() {
    let app = launch()             // -uiMock
    // start the seeded workout whose first exercise has tempo 3-1-1-0
    // (existing start helper), then:
    XCTAssertTrue(app.staticTexts.containing(
        NSPredicate(format: "label CONTAINS 'TEMPO 3·1·1·0'")).firstMatch.waitForExistence(timeout: 5))
}
```

- [ ] Generate + run:
  `xcodegen generate && xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseUITests/ActiveWorkoutFlowTests 2>&1 | tail -25`
- [ ] Commit:
  `git add Pulse/Features/ActiveWorkout/ActiveSetView.swift PulseUITests/ActiveWorkoutFlowTests.swift && git commit -m "feat(active): read-only tempo cue on the live set card [BAK-69]"`

---

## Task 6 — Plan-side display (workout / exercise detail)

Show the tempo chip on the Workout Detail exercise rows so the prescription is visible before starting. The row display string is derived in `WorkoutDetailModel` (pure, unit-testable); the view renders the model's row.

**Files:** `Pulse/Features/Library/WorkoutDetailModel.swift`, `Pulse/Features/Library/WorkoutDetailView.swift`, `PulseTests/Features/Library/WorkoutDetailModelTests.swift`

- [ ] Add a failing test to `PulseTests/Features/Library/WorkoutDetailModelTests.swift` (create the file if absent) proving `row(_:)` exposes the tempo when set:

```swift
func testRowExposesTempoWhenSet() {
    let we = WorkoutExercise(
        exercise: SampleData.byName("Bench Press"), variationID: nil, supersetGroup: nil,
        tempo: Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0),
        sets: [SetSpec(reps: 8, rir: 2, type: .working)])
    XCTAssertEqual(WorkoutDetailModel.row(we).tempo, "3·1·1·0")
}

func testRowTempoNilWhenUnset() {
    let we = WorkoutExercise(
        exercise: SampleData.byName("Bench Press"), variationID: nil, supersetGroup: nil,
        sets: [SetSpec(reps: 8, rir: 2, type: .working)])
    XCTAssertNil(WorkoutDetailModel.row(we).tempo)
}
```

- [ ] Run (expected **FAIL** — `WorkoutDetailRow` has no `tempo`):
  `xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests/WorkoutDetailModelTests 2>&1 | tail -15`
- [ ] In `WorkoutDetailModel.swift`, add `let tempo: String?` to `WorkoutDetailRow` and set it in `row(_:)` from `we.tempo?.display`:

```swift
struct WorkoutDetailRow: Identifiable, Equatable {
    let id: UUID
    let exerciseName: String
    let variationName: String
    let setSummary: String
    let tempo: String?          // NEW — we.tempo?.display, nil when unset
}

static func row(_ we: WorkoutExercise) -> WorkoutDetailRow {
    // ...existing variation/summary derivation unchanged...
    return WorkoutDetailRow(
        id: we.id, exerciseName: we.exercise.name,
        variationName: variation?.name ?? "", setSummary: summary,
        tempo: we.tempo?.display)
}
```

- [ ] In `WorkoutDetailView.swift`, render a compact `TEMPO …` chip on the row when `row.tempo != nil` (Geist Mono, Theme tokens; no chip when nil → no layout shift).
- [ ] Run (expected **PASS**) then the **full** suite:
  `xcodegen generate && xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:PulseTests/WorkoutDetailModelTests 2>&1 | tail -15`
  then `xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16' 2>&1 | tail -30`
- [ ] Commit:
  `git add Pulse/Features/Library/WorkoutDetailModel.swift Pulse/Features/Library/WorkoutDetailView.swift PulseTests/Features/Library/WorkoutDetailModelTests.swift && git commit -m "feat(detail): show tempo chip on Workout Detail rows [BAK-69]"`

---

## Manual verification checklist

Automated tests (unit + UI) are the CI gate; these are the device/visual + integration checks to run before opening the PR for review.

### Builder capture (spec AC #5)
- [ ] In the workout builder, open an exercise's set editor → a **TEMPO** row shows "None" by default.
- [ ] Tap it → the picker opens with preset chips (`3·1·1·0`, `3·0·1·0`, `0·3·1·0`) and four custom steppers (0–9).
- [ ] Pick a preset → Save → the row shows the chosen tempo; reopen the workout → it persisted.
- [ ] Build a custom tempo via steppers (incl. concentric `0` → renders `X`) → Save → persisted.
- [ ] "Clear tempo" → the exercise returns to no-tempo; the builder exercise row shows no chip.

### Live workout cue (spec AC #6)
- [ ] Start the seeded workout whose first exercise has a tempo → the live set card shows `TEMPO 3·1·1·0` near the set-type pill.
- [ ] An exercise with no tempo shows **no** cue and the card layout is unchanged vs. today.

### Plan-side display (spec AC #7)
- [ ] Open Workout Detail for a workout with a tempo-tagged exercise → the row shows the `TEMPO …` chip; untagged rows show none.

### Persistence — real Supabase round-trip (spec AC #4; integration, NOT in CI)
- [ ] Apply the migration to a dev Supabase project (`supabase migration up` / dashboard). Confirm `workout_exercises.tempo` exists as `text NULL` with the column comment.
- [ ] Save a workout whose exercise has a tempo (via the live `WorkoutGraphWriter` path) → confirm the row stores the canonical string (`"3-1-1-0"`).
- [ ] Read it back → `WorkoutExercise.tempo` decodes to the matching `Tempo`.
- [ ] **Legacy rows:** a `workout_exercises` row written before `0012` (no `tempo`) → reads back as `tempo == nil`. A malformed string in the column also decodes to `nil` (lenient parse).

### Regression / build
- [ ] `xcodebuild test -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16'` is green (full `PulseTests` + `PulseUITests`).
- [ ] `xcodebuild build -scheme Pulse -destination 'platform=iOS Simulator,name=iPhone 16'` succeeds. New files (`Tempo.swift`, `TempoPickerSheet.swift`, new test files) land in folders already globbed by `project.yml`; if any isn't picked up, run `xcodegen generate` and commit `project.yml`.

---

## Spec coverage map

| Spec acceptance criterion | Covered by |
| --- | --- |
| AC #1 — `Tempo(canonical:)` round-trips; malformed → nil | Task 1 |
| AC #2 — `display` renders concentric 0 as `X`; `perRepSeconds` sums phases | Task 1 |
| AC #3 — `WorkoutExercise` encodes/decodes with & without `tempo` (nil round-trips) | Task 2 |
| AC #4 — save/read a workout with tempo, value preserved; legacy / NULL → nil | Task 3 (InMemory unit + migration + row mapping) + Manual checklist (live Supabase) |
| AC #5 — builder: set tempo via preset & custom steppers; persists; clear → none | Task 4 + Manual checklist |
| AC #6 — live set card shows the tempo cue; no-tempo shows no cue / no layout shift | Task 5 + Manual checklist |
| AC #7 — plan-side workout/exercise detail shows the tempo chip when set | Task 6 + Manual checklist |

## Out of scope (v1 non-goals, per spec — captured as Future work)

- Active tempo pacing (metronome + Apple Watch haptics).
- Logging the *actual* tempo performed on `SessionSet` + session-history surfacing.
- Per-set tempo override.
- Tempo-aware progressive-overload / e1RM comparisons.
