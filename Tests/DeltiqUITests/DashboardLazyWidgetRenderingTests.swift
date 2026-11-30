import XCTest

/// Perf-Fund: Dashboard rendert standardmaessig mehrere schwere Widget-Karten
/// (compoundLiftChart/muscleHeatmapCard/cardioPaceChart) gleichzeitig, jede
/// mit einem eigenen vollen Walk der kompletten, unbegrenzten
/// Trainingshistorie. Ein plain `VStack` wertet ALLE davon sofort aus, auch
/// Karten unterhalb des sichtbaren Bereichs direkt nach dem App-Start -
/// verdaechtiger Hauptkandidat fuer zwei 0x8BADF00D-Watchdog-Crashes
/// (Hauptthread haengt mitten im Render fest), die innerhalb von ~20-30s
/// nach App-Start auftraten. Fix: `LazyVStack` statt `VStack` fuer den
/// Haupt-Content-Container, damit jede Widget-Karte erst berechnet wird,
/// wenn sie tatsaechlich gescrollt wird. Liest den Produktionscode direkt
/// von Disk (wie TabScrollAnchorRegressionTests), kein SwiftUI-Import
/// noetig.
final class DashboardLazyWidgetRenderingTests: XCTestCase {

    private var source: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // DeltiqUITests
                .deletingLastPathComponent() // Tests
                .deletingLastPathComponent() // repo root
                .appendingPathComponent("Sources/DeltiqUI/DashboardView.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testDashboardMainContentUsesLazyVStack() throws {
        let contents = try source

        XCTAssertTrue(
            contents.contains("LazyVStack(alignment: .leading, spacing: 18) {"),
            "Dashboard's main content container must be a LazyVStack so the heavy widget cards "
                + "(compound lifts, muscle heatmap, cardio pace) don't all compute their full "
                + "workout-history walk eagerly on every render."
        )
        XCTAssertFalse(
            contents.contains("\n                VStack(alignment: .leading, spacing: 18) {"),
            "Must not regress back to a plain (non-lazy) VStack for the main content container."
        )
    }

    func testDashboardScrollAnchorStillPresent() throws {
        let contents = try source
        XCTAssertTrue(
            contents.contains(".id(\"dashboard-top\")"),
            "Scroll-to-top anchor must survive the VStack -> LazyVStack change (same container, "
                + "same .id(), see TabScrollAnchorRegressionTests)."
        )
    }
}
