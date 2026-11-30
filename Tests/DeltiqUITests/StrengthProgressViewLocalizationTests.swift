import XCTest

/// Qualitaetsaudit (Modul UI-Reste): `exercisesSection` zeigte das Best-1RM-
/// Badge als hartcodiertes `Text("1RM*")` statt ueber `loc(...)`, obwohl der
/// Rest der Datei konsequent lokalisiert. `LocalizationCatalogParityTests`
/// validiert nur, dass referenzierte Keys existieren - dieser Test prueft
/// stattdessen, dass der Quelltext selbst den alten hartcodierten String
/// nicht mehr enthaelt.
final class StrengthProgressViewLocalizationTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/Progress/StrengthProgressView.swift"),
                encoding: .utf8
            )
        }
    }

    private static func stripLineComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let commentRange = line.range(of: "//") else { return line }
                return line[line.startIndex..<commentRange.lowerBound]
            }
            .joined(separator: "\n")
    }

    func testOneRMBadgeIsLocalized() throws {
        let cleaned = Self.stripLineComments(try source)
        guard let start = cleaned.range(
            of: "private func exercisesSection(_ summaries: [StrengthProgressCalculator.ExerciseSummary]) -> some View {"
        ) else {
            return XCTFail("exercisesSection not found")
        }
        guard let end = cleaned.range(of: "\n    }", range: start.upperBound..<cleaned.endIndex) else {
            return XCTFail("end of exercisesSection not found")
        }
        let body = cleaned[start.upperBound..<end.lowerBound]

        XCTAssertFalse(body.contains("Text(\"1RM*\")"),
                       "must not hardcode the 1RM badge text in English")
        XCTAssertTrue(body.contains("loc(\"strength.progress.exercise.oneRMBadge\")"))
    }
}
