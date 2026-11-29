import XCTest

/// Qualitaetsaudit (Modul UI-Reste): `reviewCard`s Sessions-Zeile konkatenierte
/// den rohen Count mit einem nicht pluralisierbaren Substantiv
/// (`"\(count) \(String(localized: "progress.review.sessions", ...))"`),
/// waehrend die direkt benachbarte Measurements-Zeile bereits korrekt
/// `String.localizedStringWithFormat(NSLocalizedString(...), count)` nutzt.
/// Ergebnis: "1 sessions"/"1 Einheiten" bei genau einer Session im Zeitraum.
final class ProgressHomeViewLocalizationTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/Progress/ProgressHomeView.swift"),
                encoding: .utf8
            )
        }
    }

    func testSessionsCountUsesPluralizationLikeMeasurements() throws {
        let text = try source

        XCTAssertFalse(text.contains("\\(sessionsInPeriod.count) \\(String(localized: \"progress.review.sessions\""),
                       "must not naively concatenate the raw count with a non-pluralized noun anymore")

        guard let range = text.range(of: "NSLocalizedString(\"progress.review.sessions\"") else {
            return XCTFail("expected progress.review.sessions to go through NSLocalizedString, like its sibling measurements line")
        }
        let lowerBound = text.index(range.lowerBound, offsetBy: -80, limitedBy: text.startIndex) ?? text.startIndex
        let nearby = text[lowerBound..<range.upperBound]
        XCTAssertTrue(nearby.contains("String.localizedStringWithFormat("),
                      "progress.review.sessions must be routed through String.localizedStringWithFormat for plural support")
    }
}
