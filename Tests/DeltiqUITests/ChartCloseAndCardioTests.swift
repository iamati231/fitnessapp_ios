import XCTest

/// Was am Cardio-Chart und am Schliessen der Werte-Kaestchen sonst unbemerkt
/// kaputtgehen koennte. Liest den Produktionscode direkt von Disk.
final class ChartCloseAndCardioTests: XCTestCase {

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Review UI1-14: die Auswahl im Pace-Diagramm darf nicht den ganzen Bildschirm neu aufbauen - der liest
    /// alle Trainings aus (Watchdog-Abstuerze). Sie liegt deshalb als Binding im Diagramm, nicht im `body`.
    func testDraggingOnThePaceChartDoesNotRebuildTheWholeCardioScreen() throws {
        let contents = try source("Sources/DeltiqUI/Progress/CardioProgressView.swift")
        XCTAssertTrue(contents.contains("private struct CardioPaceChart: View {"))
        XCTAssertTrue(contents.contains("@Binding var selectedPaceDate: Date?"))
    }

    /// Review UI1-18: Zahlen mit dem Trennzeichen der Sprache, abgeschnitten, ohne "kkg" und ohne eigenen lbs-Faktor.
    func testTheProgressScreensUseTheSharedNumberFormatting() throws {
        for path in ["Sources/DeltiqUI/Progress/StrengthProgressView.swift",
                     "Sources/DeltiqUI/Progress/CardioProgressView.swift"] {
            let contents = try source(path)
            XCTAssertFalse(contents.contains("\"%.1f"), path)
            XCTAssertFalse(contents.contains("k%@"), path)
            XCTAssertFalse(contents.contains("2.20462"), path)
        }
    }

    func testASingleRunShowsOnTheDashboard() throws {
        let contents = try source("Sources/DeltiqUI/DashboardView.swift")
        let start = try XCTUnwrap(contents.range(of: "// MARK: - DEL-065 Cardio-Trend-Chart"))
        let end = try XCTUnwrap(contents.range(of: "// MARK: - DEL-065 Cardio-Pace Chart data",
                                               range: start.upperBound..<contents.endIndex))
        XCTAssertTrue(contents[start.lowerBound..<end.lowerBound].contains("guard !points.isEmpty else { return nil }"))
    }

    func testATapBesideTheDashboardChartsClosesEveryValueBox() throws {
        let contents = try source("Sources/DeltiqUI/DashboardView.swift")
        let start = try XCTUnwrap(contents.range(of: ".simultaneousGesture(TapGesture().onEnded { _ in"))
        let end = try XCTUnwrap(contents.range(of: "})", range: start.upperBound..<contents.endIndex))
        for selection in ["selectedTrendDate = nil", "selectedCompoundDate = nil", "selectedCardioDate = nil"] {
            XCTAssertTrue(contents[start.lowerBound..<end.upperBound].contains(selection), selection)
        }
    }

    func testTheProgressScreensCloseTheirValueBoxOnATapBeside() throws {
        XCTAssertTrue(try source("Sources/DeltiqUI/Progress/CardioProgressView.swift")
            .contains(".onTapGesture { selectedPaceDate = nil }"))
        XCTAssertTrue(try source("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
            .contains(".onTapGesture { selectedPoint = nil }"))
    }

    func testTheCardioProgressChartSearchesInTheMiddleOfAWeek() throws {
        XCTAssertTrue(try source("Sources/DeltiqUI/Progress/CardioProgressView.swift")
            .contains("ChartDaySelection.distanceToMidWeek(from: $0.weekStart, to: sel)"))
    }

    func testFurtherCardioLinesGetTheirOwnColourAndShape() throws {
        let contents = try source("Sources/DeltiqUI/DashboardView.swift")
        XCTAssertTrue(contents.contains("[palette[2], palette[3], palette[4]]"))
        XCTAssertTrue(contents.contains("[.triangle, .diamond, .pentagon, .circle, .square]"))
        XCTAssertTrue(contents.contains("ChartLineStyleIndex.pair(forLine: next, colors: colors.count, symbols: symbols.count)"))
    }
}
