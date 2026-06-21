# Share-to-Import Workouts ("Recime for workouts") — Scoping

**Date:** 2026-06-21
**Status:** Scoping only — no build. Captured for later prioritisation. Spec/plan
review gates NOT yet taken.
**Linear:** _not yet filed_

## Problem / opportunity

Workouts live everywhere outside Pulse — Instagram reels, coach captions, Notes,
blog posts. Today the only way into Pulse is retyping them through the
`CreateWizard` → `WorkoutBuilder`. Apps like **Recime** let a user *share* a
social post and have the app extract a structured recipe. We want the equivalent
for workouts: share/paste a workout somewhere → Pulse turns it into a saved
workout the user reviews and keeps.

## How Recime actually works (and the constraint it implies)

When you "share" an Instagram reel/post via the iOS share sheet, the app receives
a **URL — not the caption text or the audio**. Recime's *backend* does the work:
1. read the post **caption**, else
2. **transcribe the reel audio**, else
3. find and **scrape the original recipe website**,
then an **LLM** structures the messy text and the user reviews before saving.

**Implication:** an on-device, no-backend parser can only read text that's
actually in the share payload — i.e. **text the user selects/shares** (a copied
caption, a Notes list, a blog) **or pastes**. A bare Instagram *link* yields no
workout on-device, and fetching IG content on-device is blocked / against ToS. So
the feature splits cleanly into two phases.

## Phased approach

### Phase 1 — Full iOS Share Extension + on-device heuristic parser (no AI)
Pulse appears in the system share sheet for **text and URLs**. A thin Share
Extension captures the shared text, hands it to the app, and the app parses it
heuristically, matches exercises against the existing catalog, and shows a review
screen before saving via the normal workout-save path. Reliable for shared/pasted
**text**; a bare link shows a "paste the text" fallback. (This is the scoped
build below.)

### Phase 2 — Supabase Edge Function + Claude (later)
A backend function takes a shared URL, fetches caption/transcript, calls **Claude**
to return structured workout JSON mapped to the catalog. It slots in **behind the
same review screen** built in Phase 1 — only the parser is swapped for a network
call. This is what unlocks true reel/link "magic."

## Architecture decision: thin extension + deep-link handoff

The Supabase **auth session, repositories, and exercise catalog all live in the
main app** (`RepositoryContainer`, `Pulse/App/AppEnvironment.swift`). Reproducing
that stack inside a memory-limited share extension (and signing it into Supabase)
is heavy and fragile. So the extension stays **thin**:

1. Extract shared text/URL (`NSExtensionItem` / `NSItemProvider`).
2. Write it to the shared **App Group** container (reuse the
   `UserDefaults(suiteName:)` pattern from `WidgetSnapshotStore`).
3. Open the app via a new deep link `pulse://import`
   (`extensionContext.open(_:)` — `UIApplication.shared.open` is unavailable in
   extensions).
4. The app reads the pending text (read-and-clear) and presents the **Import
   Review** flow, where the real catalog/repos/auth already exist.

This mirrors the established widget App-Group + `pulse://` deep-link pattern
(`WidgetDeepLink` + `AppShell.onOpenURL`), so nothing is duplicated into the
extension.

## Phase 1 components

### New Share Extension target — `project.yml` + `PulseShareExtension/`
Mirror the `PulseWidgets` target (`project.yml` lines 105–125):
- `type: app-extension`, `PRODUCT_BUNDLE_IDENTIFIER: au.com.codeheroes.pulse.share`.
- `Info.plist` (`GENERATE_INFOPLIST_FILE: NO`) with
  `NSExtensionPointIdentifier = com.apple.share-services` (the correct id — *not*
  `share-extension`) and a **dictionary** `NSExtensionActivationRule` (not
  `TRUEPREDICATE`): `NSExtensionActivationSupportsText = YES`,
  `NSExtensionActivationSupportsWebURLWithMaxCount = 1`.
- `PulseShareExtension.entitlements` with App Group `group.au.com.codeheroes.pulse`.
- Embedded dependency of the `Pulse` app target; signing inherited from
  `options.settings.base`. Re-run `xcodegen generate`. **Do not** add Supabase /
  repos / models to the extension target.

### Shared handoff store + deep link — `Pulse/Core/Import/`
- `ImportInboxStore.swift` — `UserDefaults(suiteName: "group.au.com.codeheroes.pulse")`,
  same shape as `WidgetSnapshotStore`, with a **read-and-clear**
  `takePending() -> PendingImport?` so the same text can't re-trigger on every
  relaunch. `PendingImport: Codable { rawText, sourceKind, capturedAt }`.
  Cross-compiled into **both** the app and extension targets.
- `ImportDeepLink.swift` — modelled on `WidgetDeepLink`; route `pulse://import`.

### On-device parser (the heart of Phase 1) — `Pulse/Core/Import/`
- `WorkoutTextParser.swift` — pure, `Foundation`-only, fully unit-testable.
  Input: raw text → `ParsedWorkoutDraft { name?, items: [ParsedExercise] }` where
  `ParsedExercise { rawName, setCount?, repsLow?, repsHigh?, supersetTag?, note? }`.
- Heuristics: title = first non-list line / `Push Day:` header (fallback
  "Imported workout"); set/rep tokens `4x8`, `5x5`, `3 sets x 10-12 reps`,
  `4×10` (unicode ×), ranges → low/high; strip bullets/numbering; superset markers
  `A1/A2` (group by letter) and `Superset:` blocks; ignore hashtags/URLs/emoji
  lines; unparseable lines → leftover notes (never crash).
- Maps on confirm to the domain like `WorkoutBuilderModel.addExercises`
  (`WorkoutBuilderModel.swift:91`): `setCount` → that many `SetSpec`s, `repsLow`
  → `reps`, default `rir: 2`, `type: .working`.

### Catalog matching — `Pulse/Core/Import/ExerciseMatcher.swift`
- Load via existing `ExerciseRepository.fetchCatalog()`. Layered match:
  exact (case/diacritic-insensitive) → normalized → substring
  (`localizedCaseInsensitiveContains`, same primitive as `ExercisePickerLogic`) →
  light fuzzy (token overlap / Levenshtein, thresholded), returning best match +
  confidence, or **unmatched**.
- Catalog is global/read-only (`saveExercise` not implemented), so v1 does **not**
  create new exercises. Unmatched/low-confidence rows are user-resolved via the
  existing `ExercisePickerSheet` (pre-seeded with the parsed name + suggestions)
  or explicitly skipped. **Save is blocked until every included row is matched.**

### Import Review screen — `Pulse/Features/ImportReview/`
- `ImportReviewModel.swift` (`@MainActor @Observable`) + `ImportReviewView.swift`.
- Init with raw text + `ExerciseRepository` + `WorkoutRepository`; on appear parse
  → match → build editable rows (matched / needs-pick) + editable name.
- **Reuse the builder's building blocks** without subclassing it: `SaveState`,
  `BuilderCatalogGroup`, `PickedExercise`, `ExercisePickerSheet`,
  `WorkoutBuilderModel.group(_:)`. A dedicated model (not `WorkoutBuilderModel`)
  because the builder is built around a *pre-persisted* `workoutID`
  (`WorkoutBuilderModel.swift:43`/`:182`); import starts from an unsaved draft and
  should persist only on confirm. Build a fresh `Workout` and call
  `workoutRepo.saveWorkout(...)` once.
- All styling via `Theme` tokens + Hanken Grotesk / Oswald / Geist Mono (no
  hardcoded colors/spacing, per the design-system rules).

### Deep-link wiring + in-app entry point
- Extend `AppShell.onOpenURL` (`AppShell.swift:129`): on `pulse://import`,
  `takePending()` and present `ImportReviewView`. Also `takePending()` once in the
  launch `.task` to cover **cold start** (extension launched the app from
  not-running). Read-and-clear makes both paths safe.
- Add an **"Import from text"** action to the Library create menu
  (`Pulse/Features/Library/`) presenting `ImportReviewView` with a paste box — the
  fast inner-loop for development/testing, and a no-share-sheet option for users.

## Testing strategy (Phase 1)
- **Unit (primary):** `WorkoutTextParserTests` across many formats (`4x8`,
  `3 sets x 10-12`, unicode `×`, bullets, supersets `A1/A2` & `Superset:`, noise,
  CRLF, title-with-colon, empty/garbage). `ExerciseMatcherTests` (exact /
  substring / fuzzy / unmatched against a mini-catalog). `ImportReviewModelTests`
  with the in-memory repos (parse+load populates rows; unmatched blocks save;
  resolve clears it; `makeDraft` maps sets/superset groups/targets; `save()`
  reaches `.saved`). `ImportInboxStore` / `ImportDeepLink` mirror the existing
  `WidgetSnapshotStore` / `WidgetDeepLink` tests.
- **UI (XCUITest):** in-app paste path end to end (paste → review → fix one
  unmatched → save → appears in Library) under the UI-mock path.
- **Extension:** the cross-process share-sheet glue is a manual smoke check; keep
  the untested surface to the few lines in `ShareViewController` that load the
  item provider and call `extensionContext.open`.

## Risks / edge cases
- Extension memory/jetsam → mitigated by the thin-extension design.
- Auth/session not in the extension → avoided; the app owns the session.
- App-Group double-fire / cold launch → read-and-clear `takePending()`.
- Global read-only catalog → no auto-create; unmatched rows resolved or skipped.
- IG link with no caption → clear "paste the text" fallback; the boundary where
  Phase 2 takes over.

## Key existing code to reuse
- `Pulse/Core/Widget/WidgetSnapshotStore.swift` + `WidgetDeepLink.swift` —
  templates for `ImportInboxStore` + `ImportDeepLink`.
- `Pulse/App/AppShell.swift:129` — `.onOpenURL` extension point.
- `Pulse/Features/Builders/WorkoutBuilderModel.swift` — `group(_:)`, `catalogByID`,
  set/superset handling, `SaveState`, `saveWorkout` path.
- `Pulse/Features/Builders/ExercisePickerSheet.swift` /
  `ExercisePickerLogic.swift` — resolving unmatched exercises.
- `Pulse/Core/Data/Repositories/{Workout,Exercise}Repository.swift` — save +
  catalog access.
- `project.yml` lines 105–125 — `PulseWidgets` target as the extension template.

## New files (Phase 1)
- `PulseShareExtension/{ShareViewController.swift, Info.plist, *.entitlements}`
- `Pulse/Core/Import/{ImportInboxStore, ImportDeepLink, WorkoutTextParser, ExerciseMatcher}.swift`
- `Pulse/Features/ImportReview/{ImportReviewModel, ImportReviewView}.swift`
- Tests under `PulseTests/Core/Import/` and `PulseTests/Features/Import/`
- Edits: `project.yml`, `Pulse/App/AppShell.swift`, `Pulse/Features/Library/…`
