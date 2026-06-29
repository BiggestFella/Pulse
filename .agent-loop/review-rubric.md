# Agent Loop Review Rubric

Fresh-context review has four axes. Any blocking finding stops the merge. On
high-risk work these same axes are re-run independently by the `deep-review` panel.

## Standards Review

Check the diff against this repo's documented standards.

- Does it respect architecture boundaries?
- Does it use project vocabulary correctly?
- Does it avoid shallow modules and unnecessary seams?
- Does it match local style?
- Does it avoid unrelated refactors?

**Pulse-specific (must-pass):**
- No hardcoded colors/spacing/fonts — `Theme` tokens + `PulseFont` only (`Pulse/Core/DesignSystem`).
- Data access only through repository protocols (`Pulse/Core/Data`) — no Supabase calls from views/models.
- `Pulse.xcodeproj` is never hand-edited; new files mean a `project.yml` change + `xcodegen generate`.
- New `.swift` files were added to `project.yml` and the project regenerated.
- Cross-process work (WCSession / widgets / Live Activity) stays inert under the mock path so it can't red the UI tests.

## Spec Review

Check the diff against the originating issue, PRD, or plan.

- Are acceptance criteria implemented?
- Is any requested behavior missing or partial?
- Did the implementation add unrequested behavior?
- Are out-of-scope items left alone?

## Risk Review

Check labels and touched paths.

- What is the highest applicable risk class?
- Were any high-risk paths touched? (high risk → `deep-review` panel before merge)
- Does the task's stated risk match the actual diff?
- Does the change perform any irreversible outward action? (if so → confirm with Leon)

## Test Review

Check verification quality.

- Do tests cover observable behavior through public interfaces?
- Were relevant checks run?
- Are skipped checks justified?
- Did the code reveal missing test seams that should become follow-up work?
