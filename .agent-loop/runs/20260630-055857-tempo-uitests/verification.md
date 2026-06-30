# Verification — BAK-70 Tempo XCUITest coverage

Destination: `platform=iOS Simulator,name=iPhone 17` (iOS 26.5). Commands per `.agent-loop/checks.yml`.

## build (required) — PASS
`xcodegen generate && xcodebuild ... build-for-testing` → `** TEST BUILD SUCCEEDED **`

## test (required) — PASS for this change (one pre-existing, unrelated flake)
`xcodebuild ... -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 3 test-without-building`

- **Unit (PulseTests): 563 tests, 0 failures.**
- **UI (PulseUITests): 81 tests.** Only one distinct failing test across the whole run:
  `PlanTabTests.testAssignFromPickerClosesSheet` (the "6 failures" line = this one test
  across retry iterations × test-plan repeats).
- **New TempoUITests: all 6 pass** (run in isolation, 3 iterations each):
  - `testBuilderTempoPresetShowsChipThenClears` — PASS
  - `testBuilderTempoCustomSteppersUpdatePreviewAndSave` — PASS
  - `testLiveWorkoutShowsTempoCue` — PASS
  - `testLiveWorkoutNoTempoShowsNoCue` — PASS
  - `testPlanDetailShowsTempoChip` — PASS

## The one failure is pre-existing and unrelated to this change
`PlanTabTests.testAssignFromPickerClosesSheet` fails waiting for `plan.sheet.rest`
(PlanTabTests.swift:87). **Reproduced on clean `main` @ ebbce22** (stashed this branch,
checked out main, rebuilt, ran the single test → identical failure: the schedule sheet
for the resolved `pickableDay` renders neither a `plan.sheet.pick.*` nor a
`plan.sheet.rest` button). This is the date-fragility class tracked by BAK-66 — the
Plan tab's schedule sheet content depends on the runner's calendar day. This change
touches only tempo surfaces (mock fixture, builder set-editor/tempo-picker, new test
file) and nothing in the Plan tab or scheduling. Filed as a follow-up linked to BAK-66.

## Acceptance criteria coverage (spec 2026-06-19-exercise-tempo-spec, §Testing)
- #5 Builder capture (preset + custom steppers, save + clear) — covered, PASS.
- #6 Live cue present for a tempo'd exercise; absent for one without — covered, PASS.
- #7 Plan-side chip on workout detail — covered, PASS.

## Production changes the tests exposed (verified by the now-passing tests)
- `SetEditorSheet`: the per-exercise tempo row (`set-editor-tempo`) was a `.plain`
  Button whose label held a `Spacer()`, so its center was not in the tappable content
  shape — tapping the row's middle did nothing. Added `.contentShape(Rectangle())` so
  the whole row is tappable (real tap-target fix). Also moved the nested tempo-picker
  `.sheet` out of `SheetChrome`'s `ScrollView` to a stable view root for reliable
  presentation.
- `TempoPickerSheet`: moved the `tempo.stepper.*` accessibilityIdentifier from the
  container `VStack` onto the `Stepper` so the control is addressable in UI tests.
- `SampleData`: seeded a 3-1-1-0 tempo on Push → Bench Press (the enabler).
