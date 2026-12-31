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

    /// Review ES-16: Merker zum geloeschten Bestand. Manche Schluessel stehen im
    /// Reset als Text, ein Tippfehler bliebe sonst unbemerkt.
    func testResetRemovesTheMarkersUnderTheNamesTheyAreStoredWith() throws {
        let settings = try UISourceScan.code(of: "Settings/SettingsView.swift")
        let reset = try XCTUnwrap(UISourceScan.functionBody(
            startingAt: "private func resetApp(removingFiles: Bool) async {", in: settings))
        let markers = [
            ("pref_checkin_card_skip_until", "DashboardView.swift"),
            ("plateau_insight_last_shown_at", "DashboardView.swift"),
            ("coaching_rotation_index", "DashboardView.swift"),
            ("pref_bar_type_by_exercise", "Workout/SetRow.swift"),
            ("nut_insight_", "Nutrition/NutritionDayView.swift"),
        ]
        for (key, file) in markers {
            XCTAssertTrue(try UISourceScan.code(of: file).contains("\"\(key)"), "\(key) heisst in \(file) anders")
            XCTAssertTrue(reset.contains("\"\(key)"), "\(key) bleibt stehen")
        }
        XCTAssertTrue(reset.contains("BackupService.lastAutoBackupKey"))
        XCTAssertTrue(reset.contains("BackupService.lastAutoBackupErrorKey"))
    }
}
