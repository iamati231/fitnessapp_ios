import XCTest

/// Audit-Fund (Modul 22, Programm-Auswahl). `userEnvironmentLabel` lieferte im
/// Fallback-Zweig (kein Profil mit `environment` vorhanden) hartcodiertes
/// Deutsch "alle" statt eines lokalisierten Werts, obwohl jede andere Stelle
/// dieser Datei konsequent ueber String(localized:) laeuft.
///
/// Kein ViewInspector/XCUITest-Harness vorhanden - folgt dem etablierten
/// Source-Inspection-Muster (siehe ComebackPromptSheetPercentLocalizationTests).
final class ProgramTemplatePickerUserEnvironmentLabelLocalizationTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/Workout/ProgramTemplatePickerView.swift"),
                encoding: .utf8
            )
        }
    }

    func testUserEnvironmentLabelFallbackIsLocalizedNotHardcoded() throws {
        let text = try source
        // After the filter-chips refactor, the old `userEnvironmentLabel` property was
        // replaced by a `filterRow` that uses `picker.plan.filter.all` for the "all" chip.
        guard let start = text.range(of: "private var filterRow: some View {") else {
            return XCTFail("filterRow not found at the expected signature")
        }
        guard let end = text.range(of: "\n    }\n", range: start.upperBound..<text.endIndex) else {
            return XCTFail("end of filterRow not found")
        }
        let body = String(text[start.upperBound..<end.lowerBound])
        // Strip "//"-comments before checking.
        let code = body
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let commentRange = line.range(of: "//") else { return line }
                return line[line.startIndex..<commentRange.lowerBound]
            }
            .joined(separator: "\n")

        XCTAssertFalse(code.contains("\"alle\"") || code.contains("\"Alle\""),
                       "the all-filter chip must not hardcode a German literal - other locales need their own word")
        XCTAssertTrue(code.contains("picker.plan.filter.all"),
                      "the all-filter chip must use the localized catalog key picker.plan.filter.all")
    }

    func testCatalogHasAllFallbackKeyForAllThreeLocales() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let catalog = try String(contentsOf: catalogURL, encoding: .utf8)
        XCTAssertTrue(catalog.contains("\"environment.allFallback\""))
        XCTAssertTrue(catalog.contains("\"value\" : \"alle\"") || catalog.contains("\"value\": \"alle\""),
                      "German translation must keep the original lowercase word")
        XCTAssertTrue(catalog.contains("\"value\" : \"all\"") || catalog.contains("\"value\": \"all\""))
        XCTAssertTrue(catalog.contains("tümü"))
    }
}
