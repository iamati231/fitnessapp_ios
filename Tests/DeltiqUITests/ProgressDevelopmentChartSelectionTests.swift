import XCTest

/// Nutzer-Meldung: Im „Entwicklung“-Chart passierte beim Antippen eines Punkts
/// nichts, dem Chart fehlte jede Auswahl. Liest den Produktionscode direkt von
/// Disk, kein SwiftUI-Import noetig.
final class ProgressDevelopmentChartSelectionTests: XCTestCase {

    private var sourceFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI/ProgressOverviewView.swift")
    }

    func testWeightChartShowsAndClosesTheValueBox() throws {
        let contents = try String(contentsOf: sourceFile, encoding: .utf8)
        guard let start = contents.range(of: "private var weightChart"),
              let end = contents.range(of: "// MARK: - C.", range: start.upperBound..<contents.endIndex) else {
            return XCTFail("weightChart nicht gefunden")
        }
        let chart = contents[start.lowerBound..<end.lowerBound]

        XCTAssertTrue(chart.contains(".chartOverlay"), "Ohne Overlay reagiert das Chart nicht auf Antippen")
        XCTAssertTrue(chart.contains(".chartCalloutBackground()"), "Das Werte-Kaestchen braucht den deckenden Hintergrund")
        XCTAssertTrue(contents.contains(".onTapGesture { selectedWeightDate = nil }"), "Ein Tipp daneben muss schliessen")
    }
}
