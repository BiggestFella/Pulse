# Engineering and product review

Two independent reviews examined the combined six-ticket implementation from the perspective of a lifter using Pulse and a developer maintaining its data. The product review followed the machine picker, lasting and temporary swaps, correction from history, both early-finish decisions, rolling order, and the missed-day experiment. The engineering review followed the same changes through SwiftUI, the repository protocols, local persistence and Supabase.

| Finding | Resolution |
| --- | --- |
| A lasting replacement could inherit a 100 kg prescription from the previous movement. | The database locks the slot and clears only incompatible weights in the same transaction. Reps, set IDs, ordering and weights on an unchanged movement are preserved. |
| A displayed default variation could be saved as unknown. | Newly performed sets use the displayed default. Old unlabelled sets retain their original meaning. |
| Correcting a machine could leave a per-leg or per-hand set under the old load convention. | Selecting the replacement seeds its convention and the lifter can override it. A weight-only edit preserves the existing convention. |
| The seven-day missed-workout replay excluded some morning sets when reviewed later on day 8. | The lower bound uses the start of the boundary calendar day. The replay covers unequal observation times. |
| Inspecting an alternative could count as accepting it. | The preview is neutral. A separate acceptance action records the lifter’s choice. |
| A completed session in the local queue could disappear from today’s cycle, target evidence or muscle counts during an interrupted sync. | Session and set UUIDs reconcile durable local records with confirmed results. A corrected confirmed set takes precedence. |

The trial recommendation and example outcomes are in the [product spec](../../../docs/superpowers/specs/2026-12-02-flexible-workouts-spec.md). Actual lifter choices are still needed to decide whether a suggestion should become a default.
