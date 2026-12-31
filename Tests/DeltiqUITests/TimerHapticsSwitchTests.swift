import XCTest

/// Review ES-15: der Schalter "Vibrieren" gilt auch in den Zeit-, Zirkel- und Intervall-Playern.
final class TimerHapticsSwitchTests: XCTestCase {
    func testTimedPlayersOnlyVibrateThroughTheTimerSwitch() throws {
        for file in [
            "Workout/TimedWorkoutPlayerView.swift",
            "Workout/CircuitWorkoutPlayerView.swift",
            "Workout/EnduranceIntervalPlayerView.swift",
        ] {
            let source = try UISourceScan.code(of: file)
            XCTAssertTrue(source.contains("DeltiqHaptics.timerNotify("), file)
            XCTAssertFalse(source.contains("DeltiqHaptics.notify("), file)
            XCTAssertFalse(source.contains("DeltiqHaptics.impact("), file)
            XCTAssertFalse(source.contains("FeedbackGenerator"), file)
        }
    }

    func testTheTimerVariantReadsTheSettingsSwitch() throws {
        let haptics = try UISourceScan.code(of: "Theme/DeltiqHaptics.swift")
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "func timerNotify(", in: haptics))
        XCTAssertTrue(body.contains("\"pref_timer_haptics\""))
    }
}
