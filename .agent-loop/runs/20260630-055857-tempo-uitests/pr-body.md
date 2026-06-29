## What

XCUITest coverage for per-exercise tempo, closing the gap left by [BAK-69](https://linear.app/bakinglions/issue/BAK-69) / #68 (which shipped the feature with unit coverage only — UI tests were deferred because that session ran on Linux).

Closes [BAK-70](https://linear.app/bakinglions/issue/BAK-70).

## Tests added (`PulseUITests/TempoUITests.swift`)

Covers the spec's UI acceptance criteria (`docs/superpowers/specs/2026-06-19-exercise-tempo-spec.md` §Testing 5/6/7):

- **Builder capture** — preset path (chip appears, clear removes it) and custom steppers (live preview updates, saved value lands on the row chip).
- **Live cue** — a tempo'd exercise shows `TEMPO 3·1·1·0` on the active eyebrow; an exercise without tempo shows no cue.
- **Plan-side** — the workout-detail row shows the tempo chip.

All navigation goes Library → Push → detail/editor/start (never Today's date-resolved hero), so the tests are **date-independent** (avoids the BAK-66 fragility class).

## Enabler

Seeded a `3-1-1-0` tempo on `SampleData`'s Push → Bench Press so the mock world exercises the cue/chip end to end (and previews show the feature).

## Production fixes the tests exposed

- **`SetEditorSheet`** — the per-exercise tempo row (`set-editor-tempo`) was a `.plain` Button whose label held a `Spacer()`, so its center wasn't in the tappable content shape — tapping the row's middle did nothing. Added `.contentShape(Rectangle())`. Also moved the nested tempo-picker `.sheet` out of `SheetChrome`'s `ScrollView` to a stable view root, so it presents reliably (the conditional-rebuild placement could tear the presentation down).
- **`TempoPickerSheet`** — moved the `tempo.stepper.*` accessibilityIdentifier from the container `VStack` onto the `Stepper` so the control is addressable in XCUITest.

## Verification

- `build` (required): **PASS**.
- `test` (required): **563 unit tests pass, 0 failures**; UI suite **80/81 pass**. All 6 new tempo tests pass.
- The one UI failure — `PlanTabTests.testAssignFromPickerClosesSheet` — is **pre-existing and unrelated**: reproduced on clean `main` @ ebbce22 today (date-fragility; the schedule sheet for the resolved day renders no pick/rest button). Filed as [BAK-88](https://linear.app/bakinglions/issue/BAK-88), linked to [BAK-66](https://linear.app/bakinglions/issue/BAK-66).

## Risk

Low. Touches a mock fixture, two builder-sheet view tweaks, and a new test file — no schema/migration/repository/Supabase/CI changes, no irreversible outward actions. (`risk.yml` substring-matches `Pulse/Core/Data/Mock/SampleData.swift` against the high path `pulse/core/data/`; that's a conservative over-match on a mock fixture.)

🤖 Generated with [Claude Code](https://claude.com/claude-code)
