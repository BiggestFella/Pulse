# Flexible workouts implementation plan

Build the six approved slices against their Linear acceptance scenarios. The app remains the source of actual completed sets. Repositories own persistence and SwiftUI presents choices on the existing workout, Today and history screens.

| Ticket | Main entry points | Acceptance test |
| --- | --- | --- |
| BAK-345 | ActiveSetView, MachinePickerSheet, machine and session repositories | Switch A to B to a new C, record each baseline, start a second session and inspect the preferred machine. |
| BAK-346 | SwapSheet, active and pre-workout position suggestion, workout exercise and variation pair repositories | Perform lying on Lower A, see a dated seated suggestion on Lower B. Change machines, skip a set and correct the variation. Save a deliberate lasting substitution and reopen the routine. |
| BAK-347 | ActiveWorkoutModel, active snapshot, session editor and history detail | Defer an exercise, do an unplanned movement, resume, finish early and edit the same saved set. |
| BAK-348 | ActiveSetView, set receipt and session serialization | Log target, minus one and a manually entered weight, confirm partials on just one set and correct an entry. |
| BAK-349 | Plan, Today, schedule resolver and session outcome | Configure an ordered cycle, miss dates, preview an alternate, and finish shortened sessions with each rotation choice. |
| BAK-350 | Today coverage trial, set attribution, trial preferences and responses | Replay the nine-set and three-set fixtures and compare the three trial modes. Keep Upper A first throughout. |

1. Add a failing observable test for each new engine behavior. Use the current set, variation, machine, workout and session identifiers. Exercise the real repository mapping alongside the mock behavior.
2. Add backwards-compatible data fields and owned preferences. Keep old snapshots and untagged history readable. Use narrowly scoped writes and run the migration and user-isolation checks against a disposable database.
3. Implement and integrate the workout controls, active-session recovery and changes to Today. An optional recommendation advances no workout or position by itself.
4. Generate the project with XcodeGen and run the PulseTests and PulseUITests targets on an iPhone simulator. Review the integrated changes against all six examples and the database policies.
5. Record trial alternatives and decisions locally in Pulse's private user data. A recommendation about enabling missed-day advice requires observations from the lifter.

[Product specification](../specs/2026-12-02-flexible-workouts-spec.md)
