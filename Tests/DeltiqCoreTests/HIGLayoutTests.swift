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

    func testHistoryRowsHideAZeroVolume() throws {
        let history = try source("History/WorkoutHistoryView.swift")
        XCTAssertTrue(history.contains("private var hasVolume: Bool { session.totalVolumeKg > 0 }"))
        XCTAssertEqual(history.components(separatedBy: "if hasVolume {").count - 1, 2, "mixed and strength rows")
    }

    func testASingleRecordIsNotPluralised() throws {
        XCTAssertTrue(try source("History/PRHistoryView.swift").contains("\"trophy.exercise.summary.one\""))
        let catalog = try source("Resources/Localizable.xcstrings")
        XCTAssertTrue(catalog.contains("\"trophy.exercise.summary.one\""))
        XCTAssertTrue(catalog.contains("%1$lld PR • zuletzt %2$@"))
        XCTAssertTrue(catalog.contains("%1$lld PR • last %2$@"))
    }

    func testRecordKindIconsHaveSpokenNames() throws {
        let records = try source("History/PRHistoryView.swift")
        XCTAssertTrue(records.contains(".accessibilityLabel(Text(PRKindStyle.shortLabel(kind)))"))
    }

    func testScrollingContentFadesUnderTheHeader() throws {
        XCTAssertTrue(try source("Theme.swift").contains("func deltiqScrollEdgeFade() -> some View"))
        XCTAssertTrue(try source("DashboardView.swift").contains(".deltiqScrollEdgeFade()"))
    }
}
