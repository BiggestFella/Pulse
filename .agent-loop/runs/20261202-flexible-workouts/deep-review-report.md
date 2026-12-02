# Deep review of workout recording and recovery

The high-risk review traced the data from the active set through local recovery, Supabase and the next workout. Separate product, data and engineering reviewers examined the combined implementation.

- **Who can read a workout?** Server policies isolate machines, history, position pairs, rolling schedules and trial feedback. On-device caches and recoverable workouts follow the signed-in account. A schedule request that completes after an account change cannot write its result to the next account.
- **What if the connection fails while finishing?** The app persists the chosen rotation outcome, end time and set IDs. Replaying inserts missing sets and keeps later corrections. The queue coordinates concurrent sends and rechecks that each record still needs delivery. Local write failures surface as save failures.
- **What happens at the next workout?** The cycle, coverage, setup target and position recommendation consider completed buffered work. Where a set has already synced, its confirmed corrected values take precedence. This includes corrections moving a set out of an exercise, variation or machine.
- **What if the lifter changes machines while the watch is showing a set?** The watch confirms a particular target. A delayed tap on a previous target is ignored, and an unresolved target cannot log a provisional weight. Apple Watch and Live Activity projections clear when a workout belongs to another account.
- **What qualifies as trial evidence?** The count uses completed direct working sets, calendar dates, unique set IDs and the lifter’s muscle attribution. A preview supplies no trial response. Fixture results justify offering a voluntary trial and collecting decisions before considering a default.

Automated checks cover service isolation and the UI paths. A signed device release, a production migration and real lifter feedback are separate outcomes.
