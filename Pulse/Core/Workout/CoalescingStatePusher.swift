import Foundation

/// Serialises async pushes of a latest-wins state (BAK-229).
///
/// The Live Activity used to fire one unstructured `Task` per `onChange` push —
/// three tasks for a single `logSet` (phase, restEndsAt, doneSteps) with no
/// ordering guarantee, so a quick log → skip-rest could leave the lock screen
/// stuck on the *rest* state. This pusher buffers the newest state and drains
/// it with a single in-flight task: pushes never interleave, and a burst
/// collapses to the latest state (intermediate states are skipped, which is
/// fine — every push is a full snapshot, not a delta).
@MainActor
final class CoalescingStatePusher<State> {
    private let apply: @MainActor (State) async -> Void
    private var pending: State?
    private var draining = false

    /// `apply` performs the actual async push (e.g. `Activity.update`). It is
    /// only ever awaited from one drain loop at a time, on the main actor.
    init(apply: @escaping @MainActor (State) async -> Void) {
        self.apply = apply
    }

    /// Buffer `state` as the newest truth and start a drain if none is running.
    /// A drain already in flight picks the buffered state up when its current
    /// `apply` returns — last write wins.
    func push(_ state: State) {
        pending = state
        guard !draining else { return }
        draining = true
        Task { await self.drain() }
    }

    /// Drop any buffered (not-yet-applied) state — e.g. when the target of the
    /// pushes is being torn down and a stale update must not race the teardown.
    func cancelPending() {
        pending = nil
    }

    private func drain() async {
        while let next = pending {
            pending = nil
            await apply(next)
        }
        draining = false
    }
}
