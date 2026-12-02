# Hosted macOS verification

XcodeGen generated Pulse with the sample configuration. The workflow comparison found the same clean build, strict unit-test command, UI-only retry settings, Ubuntu database reset and row-level security smoke check as on `main`. The migration-version and design-token guards passed.

The simulator fixture ran against both selectors. The earlier selector picked an iPhone on iOS 26.2 when asked for 26.5. The updated selector chose an unpaired 26.5 iPhone, preserved the local default, failed on an absent runtime, and used a paired phone when it was the only eligible device. The registration fixture rejected public and internal repositories, stopped on a failed visibility lookup, and reached a stubbed installer for a private repository. Both scripts passed shell syntax checking.

GitHub reported Pulse as public with zero registered self-hosted runners. Its first pull-request run assigned `build-test` to a GitHub-hosted runner labeled `macos-26`. The Actions job records the Xcode version followed by build, unit and UI results. The separate Ubuntu job records the fresh database and RLS checks. Results for the latest revision are on the [PR checks page](https://github.com/ch-leon/Pulse/pull/88/checks).

The prior integration verified 910 unit tests and 99 UI tests for the application being moved to hosted CI. [Baseline run](https://github.com/ch-leon/Pulse/actions/runs/46812626739)
