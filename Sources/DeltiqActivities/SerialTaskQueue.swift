import Foundation

/// Shared "run next only after the previous one truly finished" recipe.
///
/// `RestTimerActivityController`, `TimedWorkoutActivityController` and
/// `ReminderScheduler.CallQueue` each fire `async` ActivityKit/UserNotifications
/// calls that must never interleave (two un-awaited calls could otherwise let
/// an earlier one's first `await` suspend, let a later one finish, and resume
/// on top of it — scrambling the shared system state). All three used to
/// hand-roll the identical tail-chaining logic; this is the one copy.
///
/// Not itself isolated to anything: call it only from a context that already
/// serializes access to `tail` (a `@MainActor`-isolated method, or an
/// `actor`'s isolated method). This function's own body never suspends
/// before `tail` is written, so under that caller isolation the
/// read-then-write is atomic — that's the entire guarantee; `chain` adds no
/// isolation of its own. `@isolated(any)` lets one implementation serve a
/// `@MainActor`-bound caller (fire-and-forget) and a plain actor (awaited)
/// without forcing either one onto the wrong executor: invoking `operation`
/// always hops to whatever isolation it was created with.
enum SerialTaskQueue {
    @discardableResult
    static func chain(
        _ tail: inout Task<Void, Never>?,
        _ operation: @escaping @isolated(any) () async -> Void
    ) -> Task<Void, Never> {
        let previous = tail
        let task = Task {
            await previous?.value
            await operation()
        }
        tail = task
        return task
    }
}
