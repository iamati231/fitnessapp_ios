import XCTest

/// Ein Tipp auf das Wasser-Widget fuehrt zum Wassertracker. Quelltext-Pruefung: Widget, App und RootView sind nur
/// auf Apple baubar.
final class WaterWidgetDeepLinkWiringTests: XCTestCase {

    private static func source(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // DeltiqCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // root
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testTheWaterWidgetOpensTheWaterTracker() throws {
        XCTAssertTrue(try Self.source("App/DeltiqWidgets/WaterTrackerWidget.swift")
            .contains(".widgetURL(DeltiqDeepLink.water)"))
        XCTAssertTrue(try Self.source("Sources/DeltiqActivities/DeepLink.swift")
            .contains("URL(string: \"\\(scheme)://water\")!"))
        let app = try Self.source("App/Deltiq/DeltiqApp.swift")
        XCTAssertTrue(app.contains("case (\"water\", _):"))
        XCTAssertTrue(app.contains("NotificationRouter.shared.route(.waterTracker)"))
    }
}
