# BAK-70 — Tempo XCUITest coverage

**Run:** 20260630-055857-tempo-uitests
**Branch:** feature/bak-70-tempo-uitests (from main @ ebbce22)
**Issue:** https://linear.app/bakinglions/issue/BAK-70
**Spec:** docs/superpowers/specs/2026-06-19-exercise-tempo-spec.md

## Goal
Close the deferred XCUITest gap for per-exercise tempo (feature shipped in #68 with
unit coverage only; UI tests were deferred because that session ran on Linux).

## Scope
- **Enabler:** seed one tempo (3-1-1-0) on `SampleData` Push → Bench Press so the
  mock world exercises the live cue + plan chip and previews show the feature.
- **XCUITests** (`PulseUITests/TempoUITests.swift`):
  1. Builder capture via preset chip → row chip appears → clear removes it.
  2. Builder capture via custom steppers → preview updates → saved value on chip.
  3. Live workout cue: started exercise shows `TEMPO 3·1·1·0` on the eyebrow.
  4. Live workout no-tempo: an unseeded exercise shows no cue.
  5. Plan-side: workout detail row shows the tempo chip.

## Notes / deviations
- All navigation goes Library → Push → detail (never Today's date-resolved hero),
  so tests are date-independent (BAK-66 class of fragility).
- Small production tweak: moved `tempo.stepper.*` accessibilityIdentifier from the
  container VStack onto the `Stepper` so the control is addressable by XCUITest.
- Latent fix: the tempo picker's nested `.sheet` was attached inside SheetChrome's
  ScrollView and did not present under XCUITest (likely flaky on-device too); moved
  it to the top level of `SetEditorSheet.body`.
