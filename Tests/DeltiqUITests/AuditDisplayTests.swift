import XCTest

/// Audit 2026-12, S11-01 und S11-02 in der Oberflaeche. Die Stellen sind private
/// SwiftUI-Member, deshalb Quelltext-Pruefung.
final class AuditDisplayTests: XCTestCase {

    private func source(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    /// Sonst zeigen Verlauf und Zusammenfassung desselben Trainings
    /// verschiedene Paces.
    func testEveryPaceDisplayUsesTheSharedCalculation() throws {
        for file in [
            "Sources/DeltiqUI/Workout/ActiveWorkoutView.swift",
            "Sources/DeltiqUI/Workout/WorkoutSummaryView.swift",
            "Sources/DeltiqUI/History/WorkoutHistoryView.swift",
            "Sources/DeltiqUI/DashboardView.swift",
        ] {
            XCTAssertTrue(try source(file).contains("CardioPace.totals("), file)
        }
    }

    /// Ohne Schaetzung steht ein Strich da, keine "0 kg".
    func testBestEstimateTileShowsADashWithoutAnEstimate() throws {
        let view = try source("Sources/DeltiqUI/Workout/ExerciseDetailView.swift")
        let start = try XCTUnwrap(view.range(of: "labelKey: \"exercise.detail.stats.bestE1RM\""))
        let end = try XCTUnwrap(view.range(of: ".deltiqCardStyle()", range: start.upperBound..<view.endIndex))
        let tile = view[start.upperBound..<end.lowerBound]
        XCTAssertFalse(tile.contains("?? 0"))
        XCTAssertTrue(tile.contains("?? \"—\""))
    }
}
