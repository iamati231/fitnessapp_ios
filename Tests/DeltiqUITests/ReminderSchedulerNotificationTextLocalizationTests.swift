import XCTest

/// Audit-Fund (Modul DeltiqHealth+DeltiqActivities). `ReminderScheduler.
/// scheduleWaterReminders`/`scheduleMeasurementReminder` hardcoded German-only
/// notification title/body as plain string literals, inconsistent with the
/// module's own documented convention (`scheduleRestTimerEnd`/
/// `scheduleEMOMSignals` take localized title/body from the caller, because
/// DeltiqActivities has no own String-Catalog bundle). Fixed by adding
/// title/body parameters and wiring the existing onboarding.notif.water /
/// onboarding.notif.measurement catalog keys (plus new .body siblings) in at
/// both real call sites.
///
/// Kein ViewInspector/XCUITest-Harness vorhanden - folgt dem etablierten
/// Source-Inspection-Muster (siehe PlansListDeleteErrorOkLocalizationTests).
final class ReminderSchedulerNotificationTextLocalizationTests: XCTestCase {
    private func readSource(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    func testReminderSchedulerNoLongerHardcodesNotificationText() throws {
        let source = try readSource("Sources/DeltiqActivities/ReminderScheduler.swift")
        // Strip `//` comments before checking, so an explanatory comment that
        // happens to quote the old literal can't produce a false pass/fail
        // (established pitfall in this audit series).
        let codeOnly = source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let range = line.range(of: "//") else { return line }
                return line[line.startIndex..<range.lowerBound]
            }
            .joined(separator: "\n")

        XCTAssertFalse(codeOnly.contains("\"Wasser-Erinnerung\""),
                       "water reminder title must no longer be a hardcoded German literal")
        XCTAssertFalse(codeOnly.contains("\"Zeit für ein Glas Wasser"),
                       "water reminder body must no longer be a hardcoded German literal")
        XCTAssertFalse(codeOnly.contains("\"Mess-Erinnerung\""),
                       "measurement reminder title must no longer be a hardcoded German literal")
        XCTAssertFalse(codeOnly.contains("\"Trag deine wöchentlichen Messwerte"),
                       "measurement reminder body must no longer be a hardcoded German literal")
        XCTAssertTrue(codeOnly.contains("scheduleWaterReminders(everyHours intervalHours: Int, title: String, body: String)"),
                      "scheduleWaterReminders must take caller-supplied title/body, matching scheduleRestTimerEnd's convention")
        XCTAssertTrue(codeOnly.contains("scheduleMeasurementReminder(weekday: Int, hour: Int, minute: Int, title: String, body: String)"),
                      "scheduleMeasurementReminder must take caller-supplied title/body, matching scheduleRestTimerEnd's convention")
    }

    func testBothCallSitesPassLocalizedCatalogKeys() throws {
        for path in [
            "Sources/DeltiqUI/Settings/ReminderPreferencesApplier.swift",
            "Sources/DeltiqUI/Settings/SettingsAppExperienceView.swift",
        ] {
            let source = try readSource(path)
            XCTAssertTrue(source.contains("String(localized: \"onboarding.notif.water\", bundle: .module)"),
                          "\(path) must pass the localized water-reminder title")
            XCTAssertTrue(source.contains("String(localized: \"onboarding.notif.water.body\", bundle: .module)"),
                          "\(path) must pass the localized water-reminder body")
            XCTAssertTrue(source.contains("String(localized: \"onboarding.notif.measurement\", bundle: .module)"),
                          "\(path) must pass the localized measurement-reminder title")
            XCTAssertTrue(source.contains("String(localized: \"onboarding.notif.measurement.body\", bundle: .module)"),
                          "\(path) must pass the localized measurement-reminder body")
        }
    }

    func testCatalogHasNewBodyKeysWithAllThreeLocales() throws {
        let catalog = try readSource("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        for key in ["onboarding.notif.water.body", "onboarding.notif.measurement.body"] {
            guard let start = catalog.range(of: "\"\(key)\": {") else {
                XCTFail("\(key) not found in catalog")
                continue
            }
            guard let end = catalog.range(of: "\n    }", range: start.upperBound..<catalog.endIndex) else {
                XCTFail("end of \(key) entry not found")
                continue
            }
            let entry = catalog[start.upperBound..<end.lowerBound]
            XCTAssertTrue(entry.contains("\"en\""), "\(key) missing en locale")
            XCTAssertTrue(entry.contains("\"de\""), "\(key) missing de locale")
            XCTAssertTrue(entry.contains("\"tr\""), "\(key) missing tr locale")
        }
    }
}
