import XCTest

/// Review ES-03: der App-Reset leerte nicht alle Navigationsstapel; ein neues
/// Onboarding baute danach Ansichten geloeschter Eintraege wieder auf.
final class AppResetCompletenessTests: XCTestCase {

    func testResetClearsEveryNavigationStack() throws {
        let navigation = try UISourceScan.code(of: "AppNavigation.swift")
        let declaration = try NSRegularExpression(pattern: "public var (\\w+Path)\\b")
        let paths = declaration
            .matches(in: navigation, range: NSRange(navigation.startIndex..., in: navigation))
            .compactMap { Range($0.range(at: 1), in: navigation).map { String(navigation[$0]) } }
        XCTAssertGreaterThanOrEqual(paths.count, 4, "Kontrolle: die Stapel werden gefunden")

        let settings = try UISourceScan.code(of: "Settings/SettingsView.swift")
        let reset = try XCTUnwrap(UISourceScan.functionBody(
            startingAt: "private func resetApp(removingFiles: Bool) async {", in: settings))
        for path in paths {
            XCTAssertTrue(reset.contains("navigation.\(path) = NavigationPath()"), "\(path) bleibt stehen")
        }
    }
}
