# Risk Report — BAK-70

## Highest risk class: HIGH → auto-merge only after `deep-review` panel

### Touched paths
| Path | Matched rule | Class |
|------|--------------|-------|
| `Pulse/Core/Data/Mock/SampleData.swift` | path_risk.high `pulse/core/data/` (substring) | **high** |
| `Pulse/Features/Builders/SetEditorSheet.swift` | path_risk.medium `pulse/` | medium |
| `Pulse/Features/Builders/TempoPickerSheet.swift` | path_risk.medium `pulse/` | medium |
| `PulseUITests/TempoUITests.swift` | path_risk.low `pulseuitests/` | low |
| `.agent-loop/runs/…` | (run artifacts) | n/a |

### Labels
BAK-70 carries no `risk:*` label; nature is "tests" (label-risk low).

### Assessment
- The **high** classification comes solely from the path substring `pulse/core/data/`
  matching `Pulse/Core/Data/Mock/SampleData.swift`. That rule is intended for the live
  Supabase client + repositories; the actual edit is a **mock fixture** (one seeded
  tempo string) plus a UI sheet tap-target fix and a new UI-test file. Per risk.yml the
  policy is deliberately conservative ("over-matching is cheap; a high match only routes
  to the robot panel, never a human"), so this is classified **high** and routed to the
  `deep-review` adversarial panel before merge.
- **No irreversible outward actions** (no deploy, no `apply_supabase_migration`, no
  remote-data delete, no email/Slack, no force-push). So there is **no human gate** —
  this can auto-merge once the deep-review panel passes.

### Stated-vs-actual
Declared scope (add UI tests) matches the diff. The two small production changes
(`contentShape` tap-target fix; nested-sheet placement) are within the spirit of the
ticket — they are what made the speced builder-capture UI reachable/testable — and are
documented in the PR body.
