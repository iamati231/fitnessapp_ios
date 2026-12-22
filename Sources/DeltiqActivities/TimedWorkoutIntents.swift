#if os(iOS)
import Foundation
import AppIntents

/// Live Activity buttons for the active timed workout: Pause, Resume, and (circuit
/// rest only) Skip Rest. Each just forwards to `WorkoutIntentRelay.shared.send(_:)`.
///
/// `LiveActivityIntent.perform()` is documented to run in the containing app's own
/// process (launching it in the background if it isn't already running), not a
/// widget extension - the same process the active player's SwiftUI view subscribes
/// from via `WorkoutIntentRelay.subscribe()`. That is what makes the relay's plain
/// in-memory `AsyncStream` enough here; no App Group or Darwin notification needed.
///
/// No `@Parameter` on any of the three: every intent targets whichever workout is
/// currently active through the singleton relay, so there is nothing to resolve or
/// ask the user about.

/// Pauses the active timed workout.
public struct PauseWorkoutIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Pause"

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        WorkoutIntentRelay.shared.send(.pause)
        return .result()
    }
}

/// Resumes a paused timed workout.
public struct ResumeWorkoutIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Resume"

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        WorkoutIntentRelay.shared.send(.resume)
        return .result()
    }
}

/// Circuit rest-skip only: the widget shows this button while a circuit round's
/// rest is counting down, to end the rest early.
public struct SkipPhaseIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Skip Rest"

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        WorkoutIntentRelay.shared.send(.skipPhase)
        return .result()
    }
}
#endif
