import XCTest

/// Nutzer-Meldung zum „Compound-Lift-Trend“: flache Linien, ein Kaestchen mit
/// Werten von verschiedenen Tagen, fehlende Uebungen nach nur einer Einheit und
/// Kilo trotz Pfund-Einstellung. Liest den Produktionscode direkt von Disk.
final class DashboardCompoundChartTests: XCTestCase {

    private func source() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Sources/DeltiqUI/DashboardView.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Die Zeichen-Funktion heisst `lineSwatch`; ein alter Aufruf kompiliert nicht.
    func testNoCallerUsesTheOldSwatchName() throws {
        XCTAssertFalse(try source().contains("cardioSwatch("))
    }

    private func compoundSection() throws -> Substring {
        let contents = try source()
        let start = try XCTUnwrap(contents.range(of: "private var compoundSeries"))
        let end = try XCTUnwrap(contents.range(of: "// MARK: - DEL-069", range: start.upperBound..<contents.endIndex))
        return contents[start.lowerBound..<end.lowerBound]
    }

    func testASingleSessionAlreadyShowsAsAPoint() throws {
        let section = try compoundSection()
        XCTAssertTrue(section.contains("guard !points.isEmpty else { return nil }"))
        XCTAssertFalse(section.contains("points.count >= 2"))
    }

    func testTheValueBoxNamesARealTrainingDay() throws {
        XCTAssertTrue(try compoundSection().contains(
            "ChartDaySelection.nearestDate(to: sel, in: visibleCompound.flatMap(\\.points).map(\\.date)"))
    }

    func testValuesFollowTheWeightUnitSetting() throws {
        let section = try compoundSection()
        XCTAssertTrue(section.contains("\"1RM (\\(unit.weightLabel))\""))
        XCTAssertTrue(section.contains("unit.fromKg(point.oneRM)"))
        XCTAssertFalse(section.contains("1RM (kg)"))
        XCTAssertFalse(section.contains(" kg\")"))
    }

    func testTheAxisFollowsTheVisibleLines() throws {
        let section = try compoundSection()
        XCTAssertTrue(section.contains("let shownPoints: [CompoundPoint] = visibleCompound.flatMap(\\.points)"))
        XCTAssertFalse(section.contains("let allOneRMValues = series."))
    }

    func testEachLiftKeepsItsShape() throws {
        let section = try compoundSection()
        XCTAssertTrue(section.contains(".symbol(symbol)"))
        XCTAssertFalse(section.contains(".symbol(by:"))
    }
}
