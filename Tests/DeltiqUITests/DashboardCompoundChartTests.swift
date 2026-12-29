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
        XCTAssertFalse(try compoundSection().contains("points.count >= 2"))
    }

    func testTheValueBoxNamesARealTrainingDay() throws {
        XCTAssertTrue(try compoundSection().contains("ChartDaySelection.nearestDate"))
    }

    func testValuesFollowTheWeightUnitSetting() throws {
        let section = try compoundSection()
        XCTAssertFalse(section.contains("1RM (kg)"))
        XCTAssertFalse(section.contains(" kg\")"))
    }

    func testTheAxisFollowsTheVisibleLines() throws {
        XCTAssertFalse(try compoundSection().contains("let allOneRMValues = series."))
    }

    func testEachLiftKeepsItsShape() throws {
        XCTAssertFalse(try compoundSection().contains(".symbol(by:"))
    }
}
