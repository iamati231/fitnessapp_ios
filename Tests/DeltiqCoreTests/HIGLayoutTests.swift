import XCTest

/// Layout-Befunde aus dem HIG-Review. SwiftUI baut nur in der Apple-CI, deshalb prueft der Test den Quelltext.
final class HIGLayoutTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Repo
        return try String(contentsOf: root.appendingPathComponent("Sources/DeltiqUI/\(path)"), encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    func testHeaderTitlesScaleWithTheSystemTextSize() throws {
        let theme = try source("Theme.swift")
        XCTAssertTrue(theme.contains("@ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 24"))
        XCTAssertTrue(theme.contains("@ScaledMetric(relativeTo: .caption2) private var eyebrowSize: CGFloat = 11"))
        XCTAssertFalse(theme.contains(".frame(height: 52)"), "a fixed header height clips larger text")
    }

    func testHistoryRowsDoNotTruncateDatesAndNames() throws {
        let history = try source("History/WorkoutHistoryView.swift")
        XCTAssertFalse(history.contains(".frame(width: 44, height: 44)"), "44 pt are too narrow for a date like 29. Dez.")
        let title = history.components(separatedBy: "Text(session.displayDayName)").last?.prefix(200) ?? ""
        XCTAssertTrue(title.contains(".lineLimit(2)"), "a workout name may use a second line")
    }
}
