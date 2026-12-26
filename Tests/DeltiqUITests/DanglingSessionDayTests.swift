import Foundation
import XCTest

/// Audit S1-01: Builds bis 164 hatten keine Inverse zu `WorkoutSession.day`, ein geloeschter Tag
/// kann dort noch referenziert sein. Die Referenz zu lesen ist sicher, jede Eigenschaft darauf
/// beendet die App (`docs/TESTFLIGHT_CRASH_164.md`). Deshalb laeuft alles ueber `liveDay`.
/// Quelltext-Test: die echte Zeile laesst sich nicht erzeugen, und der Absturz waere nicht fangbar.
final class DanglingSessionDayTests: XCTestCase {
    /// `session.day`/`open.day` ausser Nil-Vergleich und reinem Identitaets-Lesen.
    private let propertyRead = #"\b(session|open)\.day\b(?!\s*[!=]=)(?!\?\.persistentModelID)"#

    private func matches(_ pattern: String, in source: String) throws -> [String] {
        let regex = try NSRegularExpression(pattern: pattern)
        return source.components(separatedBy: "\n").filter { line in
            regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
    }

    func testNoViewOrWriterReadsThroughTheStoredDay() throws {
        let files = [
            "Extensions/WorkoutSession+DisplayName.swift",
            "DashboardView.swift",
            "History/WorkoutHistoryView.swift",
            "Workout/WorkoutSummaryView.swift",
            "Workout/HealthWorkoutWriter.swift",
            "Workout/ActiveWorkoutView.swift",
            "Workout/TimedWorkoutPlayerView.swift",
            "Workout/CircuitWorkoutPlayerView.swift",
            "../DeltiqData/ProgressionApplicator.swift",
        ]
        for file in files {
            let source = try UISourceScan.code(of: file)
            XCTAssertEqual(try matches(propertyRead, in: source), [], file)
        }
    }

    func testTheSessionTitleDoesNotReadTheImplicitDay() throws {
        let source = try UISourceScan.code(of: "Extensions/WorkoutSession+DisplayName.swift")
        XCTAssertEqual(try matches(#"(?<![A-Za-z.])day\?\.|if let day \{"#, in: source), [])
    }

    func testSnapshotFallbacksGoThroughTheLiveDay() throws {
        let source = try UISourceScan.code(of: "../DeltiqData/WorkoutSessionContentSnapshotFirst.swift")
        XCTAssertTrue(source.contains("public var liveDay: TrainingDay?"))
        XCTAssertEqual(try matches(#"\{ day\?\.|return day\?\."#, in: source), [])
    }

    /// Laeuft bei jedem Start: hier haette eine verwaiste Referenz eine Absturzschleife ergeben.
    func testTheLaunchBackfillStartsFromTheDays() throws {
        let source = try UISourceScan.code(of: "../DeltiqData/LibrarySeeder.swift")
        let body = try XCTUnwrap(UISourceScan.functionBody(
            startingAt: "func backfillAdHocDayLocalizationIfNeeded(", in: source
        ))
        XCTAssertEqual(try matches(#"session\.day\b"#, in: body), [])
        XCTAssertTrue(body.contains("FetchDescriptor<TrainingDay>"))
    }
}
