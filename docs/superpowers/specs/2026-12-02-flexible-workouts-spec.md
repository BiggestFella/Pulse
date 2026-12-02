# Flexible workouts

The six approved Pulse tickets define the behavior below. The gym examples use fictional loads and names.

## BAK-345 · Add and switch machines during a workout with machine-specific targets

First priority for the workout changes. A lifter may use three different leg-extension machines for the same movement. Each has its own working weights, and sets on all three contribute to the same quad total.

**Acceptance criteria**

- Show the selected machine beside the set target. Tapping its name shows the preferred machine and the alternatives saved for this exercise. Each can be identified by name, optional location or notes, and an optional photo. A second tap switches machines and returns to the same set.
- Offer **Add machine** in that picker during a workout. A nickname is enough to select it and log its first set. Notes and an on-device photo can be added immediately or later. Machine tracking is optional for each exercise.
- Refresh the target from the performed exercise, variation, machine and load convention. Show the date and working sets behind it. A new setup starts with an editable first-set baseline. Keep old untagged history identifiable and allow individual sets to be tagged when recognised.
- Save the apparatus on each completed set. A one-off change affects subsequent sets. The preferred machine comes up again on the next visit unless the lifter changes that preference.
- Check a machine with uneven stack increments and a movement logged per hand or per leg. The suggested weight must be selectable on the chosen setup, and the display must make the load and rep convention clear.

**Gym test**

Log one set on the usual machine, tap a known backup and check its own prior numbers, then add a third machine. Reopen the exercise next session and verify the preferred machine and all three histories.

[Linear ticket](https://linear.app/bakinglions/issue/BAK-345/add-and-switch-machines-during-a-workout-with-machine-specific-targets)

## BAK-346 · Suggest the next exercise position from the variation actually trained

For movements the lifter wants to alternate, use the last position actually trained across the relevant workouts. A temporary equipment substitution and a deliberate change of preference should have different effects on future sessions.

**Acceptance criteria**

- During a workout, offer a quick “today only” swap and a deliberate “make this my usual” action. Keep the usual movement and its alternatives accessible on the next visit.
- When an alternating pair is enabled, use the most recent completed working sets across the pair, including a swap made on the other training day. Show the dated reason for the next suggestion and allow an override.
- Opening a preview or skipping an exercise contributes zero performed sets. A correction to the recorded variation feeds the next suggestion. Changing physical machines for the same variation changes which weights are comparable and preserves the performed position.
- Keep a third variation, such as standing curl, identifiable in history. Confirm how the lifter wants that position treated before including it in the seated/lying alternation.

**Gym test**

Lower A prescribes seated curls, but the lifter completes lying curls. Lower B also prescribes lying. Pulse should offer seated with the explanation “You did lying on Lower A.” A lasting preference change for a disliked movement should still apply when that workout returns.

[Linear ticket](https://linear.app/bakinglions/issue/BAK-346/suggest-the-next-exercise-position-from-the-variation-actually-trained)

## BAK-347 · Reorder a live workout, finish early, and correct logged sets

A lifter may move an exercise later while a machine is occupied, log an unplanned movement, shorten a session or realise that a set was recorded against the wrong exercise. The workout record needs to show the sequence actually performed.

**Acceptance criteria**

- Move a planned exercise later, return to outstanding work, or add an unplanned exercise during the session. Reaching the last planned exercise with earlier work outstanding must leave a clear way to return to it.
- Finish early and save exactly the sets performed. Resuming an interrupted workout restores the completed and outstanding work, including changes of order.
- Store performed order separately from template position so history and future comparisons can distinguish a lift done first from one done later.
- Correct a logged set’s exercise, variation, machine, weight or reps during the workout or from a completed session. Corrections update the same result, the receipt and the data used for future targets.

**Gym test**

Do rows first, defer flys, add another movement, return to flys and finish before the last accessory. Restart the app mid-workout. Verify the receipt shows the actual order with each completed set once, then correct a prior load and check the next comparison.

[Linear ticket](https://linear.app/bakinglions/issue/BAK-347/reorder-a-live-workout-finish-early-and-correct-logged-sets)

## BAK-348 · Speed up set-card logging and show exercise cues

Between sets the lifter needs the target, a fast way to submit what happened, and the next set. The existing card supports one-tap logging, steppers and manual numeric entry.

**Acceptance criteria**

- Keep one-tap confirmation of the suggested result. Provide an immediate way to log common rep differences such as one or two fewer, and keep exact entry available for extra reps or a different weight.
- Show one or two saved setup or technique cues when an exercise starts. They should be available again on demand while keeping later set cards easy to scan.
- Allow the lifter to confirm lengthened partials when performed. Store full reps separately. Leaving a prescribed finisher unconfirmed records only the work actually reported.
- Allow a mistaken quick entry to be corrected. The next target should use the corrected result.

**Gym test**

Log one set exactly on target, one a rep below target and one above target at a different load. Confirm partials on just one set and check that the receipt and subsequent targets reflect all three actual results.

[Linear ticket](https://linear.app/bakinglions/issue/BAK-348/speed-up-set-card-logging-and-show-exercise-cues)

## BAK-349 · Show the next planned workout in a rolling program on Today

A rolling upper/lower program can land on different weekdays as sessions move. Today should open on the next planned session after time away and let the lifter choose a different workout when arriving at the gym.

**Acceptance criteria**

- Support an ordered workout cycle, preferred rest days and a manual choice for today. Honour explicit dated choices and keep existing weekday-based plans usable.
- Explain which workout is next. Rest days, missed dates and opening or dismissing a preview do not consume a session. If the lifter switches workouts, keep the displaced session available.
- Let the lifter indicate whether a shortened session counts towards the rotation. Advance the cycle from the recorded outcome.
- If **Upper A** is next after missed days, show **Upper A first**, ready to start. If testing supports surfacing a muscle-coverage suggestion, show Lower underneath as an optional switch with its reason.

**Gym test**

Miss several days, preview Lower, dismiss it and start Upper A. Verify the preview did not advance the cycle. Repeat with a deliberate switch and with a shortened session.

[Linear ticket](https://linear.app/bakinglions/issue/BAK-349/show-the-next-planned-workout-in-a-rolling-program-on-today)

## BAK-350 · Track working sets per muscle and test missed-day workout suggestions

The lifter wants to see which muscles are below their personal set targets and decide whether to adjust the next workout. The counting requirement is concrete. The rule for offering a missed-day suggestion needs testing.

**Inputs to validate**

- Count completed working sets against a personal target for each muscle and show its last-trained date. Support distinctions such as quads, hamstrings and calves, and side versus rear delts. Make the proposed treatment of compound lifts, secondary muscles and finishers explicit.
- Recalculate after swaps and corrections. A skipped exercise adds zero sets, two completed sets add two, and switching physical machines counts each completed set once.

**Trial**

- Compare the planned session alone, a suggestion based on set shortfall alone, and one that also uses time since training. Try an exercise substitution, a set-count adjustment and an optional switch to another session. Show the counts and date behind each suggestion.
- Use a seven-day fixture with three curl sets on days 1, 4 and 7. On day 8 there are nine direct curl sets and the most recent is one day old. Hold out days 4 and 7 to simulate missed sessions. The result should be three sets, last trained seven days ago. A crunch scheduled and skipped on day 7 must leave its last-performed date unchanged.
- Include a recently trained muscle below target, a muscle already at target, and a long break or incomplete history. In every case where Upper A is scheduled, show Upper A first. Lower can be offered underneath and remains optional.

**Outcome**

Record when the lifter would accept, ignore or dismiss the suggestion and why. Recommend whether to implement, revise or defer it, with evidence for a lookback period, a threshold for surfacing a suggestion and cases where staying quiet worked better. Those settings are trial variables.

### Trial recommendation, 2 December 2026

Keep **Planned workout alone** as the default and defer automatic missed-day suggestions. The replay establishes how to count sets. It cannot establish whether a lifter welcomes a change of plan.

| Seven-day lookback fixture on day 8 | Working sets | Last trained | What the trial should offer |
| --- | ---: | --- | --- |
| Three curl sets each on days 1, 4 and 7 | 9 | 1 day ago | With an eight-set target, keep Upper A first and show no hamstring suggestion. |
| Days 4 and 7 held out | 3 | 7 days ago | With the same target, the five-set shortfall qualifies for an optional Lower under Upper A. |
| Crunch scheduled on day 7 and skipped | 0 new sets | Earlier completed crunch | The skipped slot supplies no evidence of training. |
| Incomplete history | Unknown recency | No completed set | The recency mode waits for a recorded date. The shortfall-only mode can still be compared when other history is available. |

The seven-day window includes training on the boundary calendar date, even when a morning session is reviewed that evening. A one-set minimum deficit and a three-day minimum since training are starting values for the comparison. In the mixed fixture, a recently trained muscle still qualified under shortfall alone, while the recency rule preferred a muscle trained six days ago. A muscle at its target produced no suggestion. All three thresholds remain adjustable.

Evaluate the options against the lifter’s saved accept, ignore and dismiss choices and their reasons. Compare how often a suggestion helped after missed days with how often it interrupted a workout they preferred. Physical gym responses are still needed to choose a default, a threshold or a different lookback.

[Linear ticket](https://linear.app/bakinglions/issue/BAK-350/track-working-sets-per-muscle-and-test-missed-day-workout-suggestions)
