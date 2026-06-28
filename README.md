# Pulse

A native iOS (SwiftUI) solo workout tracker. Follow a program, run a workout
(log sets with rests, supersets, swaps, history), plan on a calendar, build
routines in a library, and review stats / PRs / history.

## Setup
1. Install XcodeGen: `brew install xcodegen`
2. Generate the project: `xcodegen generate`
3. Open `Pulse.xcodeproj` in Xcode (15+), select the `Pulse` scheme, run.

## Running on your device — the 7-day expiry
Pulse is signed with a **free Personal Team** (`DEVELOPMENT_TEAM` in
`project.yml`), not the paid Apple Developer Program. Apps installed on-device
this way **stop launching after 7 days** when the provisioning profile expires —
iOS shows a message like *"Unable to Verify App"* / *"App is no longer
available"* and refuses to open it. This is **not** a bug in Pulse; nothing in
the code produces that message.

To bring it back, just re-sign by rebuilding:
1. Plug your iPhone into the Mac.
2. `xcodegen generate`
3. Open `Pulse.xcodeproj`, pick the **Pulse** scheme + your device, hit **Run**.

That resets the 7-day clock. If iOS still blocks it, trust the developer cert
under **Settings → General → VPN & Device Management** on the phone.

To avoid the weekly chore, join the paid **Apple Developer Program** ($99/yr):
on-device builds then last ~1 year, and you can install over-the-air via
TestFlight (no cable, no 7-day expiry).

## Backend
Supabase (Postgres). Schema migrations live in `supabase/`.

## Conventions & workflow
See `CLAUDE.md`. Every feature: brainstorm → spec → plan → build → review,
with human approval gates. Specs in `docs/superpowers/specs/`, plans in
`docs/superpowers/plans/`.
