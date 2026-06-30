# Risk Report — BAK-81

## Highest risk class: MEDIUM → auto-merge (checks + fresh review)

### Touched paths
| Path | Matched rule | Class |
|------|--------------|-------|
| `Pulse/Features/ActiveWorkout/ActiveWorkoutModel.swift` | path_risk.medium `pulse/` | medium |
| `Pulse/Features/ActiveWorkout/ActiveSetView.swift` | path_risk.medium `pulse/` | medium |
| `Pulse/Features/ActiveWorkout/ActiveWorkoutFlowView.swift` | path_risk.medium `pulse/` | medium |
| `Pulse/Features/Builders/ExercisePickerSheet.swift` | path_risk.medium `pulse/` | medium |
| `PulseTests/ActiveWorkout/ActiveWorkoutModelTests.swift` | path_risk.low `pulsetests/` | low |

### Labels
No `risk:*` label. Nature: user-visible bugfix in app sources (medium).

### Assessment
- Highest = **medium**. No high-risk paths touched (no `core/data`, supabase, CI,
  secrets, auth). No schema/migration.
- **No irreversible outward actions** (no deploy/migration/email/Slack/force-push) → no
  human gate.
- Stated scope (fix suggestion/baseline after swap + two minors) matches the diff.
  Behavior change is user-visible (suggestion seed, PR count, SWAPPED eyebrow) — covered
  by unit tests; medium is the right class → auto-merge once checks + fresh review pass.
