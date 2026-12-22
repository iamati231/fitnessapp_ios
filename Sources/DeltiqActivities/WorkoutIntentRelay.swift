import Foundation

/// Bridge between `LiveActivityIntent.perform()` and the active player's SwiftUI view.
///
/// Intents call `send(_:)` to dispatch a command; the player subscribes once
/// with `subscribe()` and consumes commands from the returned `AsyncStream`.
/// A second `subscribe()` call finishes the first stream and returns a fresh one.
@MainActor
public final class WorkoutIntentRelay {

    public static let shared = WorkoutIntentRelay()

    public enum Command: Equatable, Sendable {
        case pause
        case resume
        case skipPhase
    }

    private var continuation: AsyncStream<Command>.Continuation?

    init() {}

    /// Returns an `AsyncStream<Command>` that receives every subsequent
    /// `send(_:)` call. Calling this a second time finishes the previous
    /// stream and starts a fresh one.
    public func subscribe() -> AsyncStream<Command> {
        continuation?.finish()
        return AsyncStream { continuation in
            self.continuation = continuation
        }
    }

    /// Delivers `command` to the current subscriber, if any.
    /// Safe to call when no subscriber is active (no-op).
    public func send(_ command: Command) {
        continuation?.yield(command)
    }
}
