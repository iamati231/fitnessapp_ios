import XCTest

/// Gleiches Muster wie ProgressViewsSnapshotComputedPropertiesTests, hier fuer
/// die Timer-getriebenen Workout-Player: `exercises` ruft bei jedem Zugriff
/// `SessionContentResolver.resolve(snapshot:liveExercises:)` neu auf, und die
/// ForEach-Zeilen lasen zusaetzlich `exercises.count` noch einmal INNERHALB
/// der eigenen Row-Closure (N+1 Re-Resolves fuer N Uebungen) - identischer
/// Fund wie der, der zu den zwei 0x8BADF00D-Crashes in den Progress-Screens
/// fuehrte (ProgressViewsSnapshotComputedPropertiesTests), hier aber in einer
/// View, die waehrend eines laufenden Workouts dank BackgroundAudioKeepAlive
/// auch im Hintergrund weiterlaeuft. Fix: `let exercises = self.exercises`
/// einmal am Anfang von `validBody`/`workingContent` snapshotten - exakt das
/// Muster, das ActiveWorkoutView fuer denselben Resolver-Aufruf schon nutzt.
/// Liest den Produktionscode direkt von Disk, kein SwiftUI-Import noetig.
final class TimedWorkoutExercisesSnapshotTests: XCTestCase {

    private func sourceFile(_ relativePath: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent(relativePath)
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    func testTimedWorkoutPlayerViewSnapshotsExercisesForBothPlayers() throws {
        let contents = try String(
            contentsOf: sourceFile("Sources/DeltiqUI/Workout/TimedWorkoutPlayerView.swift"),
            encoding: .utf8
        )
        // AMRAPPlayerView.validBody and the ForTime player's validBody each need
        // their own snapshot - one per struct, not shared state.
        XCTAssertGreaterThanOrEqual(
            occurrences(of: "let exercises = self.exercises", in: contents), 2,
            "AMRAP and ForTime validBody must each snapshot `exercises` once before building "
                + "their ForEach, instead of re-invoking SessionContentResolver.resolve per row."
        )
    }

    func testCircuitWorkoutPlayerViewSnapshotsExercises() throws {
        let contents = try String(
            contentsOf: sourceFile("Sources/DeltiqUI/Workout/CircuitWorkoutPlayerView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(
            contents.contains("let exercises = self.exercises"),
            "workingContent must snapshot `exercises` once before building its ForEach, instead "
                + "of re-invoking SessionContentResolver.resolve per row."
        )
    }
}
