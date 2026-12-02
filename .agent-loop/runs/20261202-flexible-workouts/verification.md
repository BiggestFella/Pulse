# Verification for Pulse flexible workouts

The integration was built with XcodeGen and Xcode 27.2 for an iPhone simulator. The project retains its iOS 17 deployment target. Test simulator builds use the sample configuration and mock repositories.

| Check | Evidence |
| --- | --- |
| Full strict unit suite | 910 tests passed on iPhone 17 with zero failures. UI retries are disabled for this suite. |
| Real SwiftUI flows | Simulator tests exercised in-workout machine add and switch, quick logging and receipt corrections, temporary and usual swaps, both shortened-session outcomes, cycle configuration, and previewing an optional Lower workout before accepting it. |
| Offline recovery and history | Tests covered an interrupted finish, stable IDs and rotation choice, queue write failure, concurrent retries, accounts changing during requests, missing child sets, and corrections moved to a different machine or variation. The focused history suite passed 14 tests. |
| Fresh database and RLS | PostgreSQL 17 applied migrations 0001 through 0029 and the seed. The repository’s two-account smoke passed and rolled back its fixtures. It checks a changed usual movement clears only incompatible weights, returns actual performed-position evidence and preserves a corrected set during replay. |
| Repository guards | Unique migration versions, design tokens and `git diff --check` passed. |
| Full UI suite | 99 tests passed locally on the iPhone 17 simulator with zero failures. The complete run took 23 minutes 39 seconds. |
| Hosted Supabase stack | The [GitHub migration job](https://github.com/ch-leon/Pulse/actions/runs/46809381098/job/143215436390) passed on the published integration. It started the Docker stack, reset it, applied migrations and seed, and ran the two-account smoke. The current CLI uses the `local_smtp` configuration name. |
| GitHub macOS job | The [PR checks](https://github.com/ch-leon/Pulse/pull/87/checks) track the separate hosted result. At verification time GitHub was waiting for a registered Pulse macOS runner. |

The [trial fixture](../../../docs/superpowers/specs/2026-12-02-flexible-workouts-spec.md) gives nine hamstring sets with the last session one day ago, or three sets last trained seven days ago when the two later workouts are removed. The result also holds when the boundary workout took place earlier in the day.

The full Supabase Docker stack runs in the hosted job. Local database verification used a disposable Unix-socket PostgreSQL server. The simulated UI and database fixtures do not provide real gym feedback or a signed device deployment.
