import Foundation
import XCTest

/// Der Schluessel steckt in `ExerciseSpec.coachingRationale` ("key:...") und wird erst zur Laufzeit aufgeloest - der
/// Paritaetstest sieht ihn im Quelltext nicht.
final class GentleCardioLocalizationTests: XCTestCase {

    func testTheGentleCardioRationaleIsTranslated() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        let entry = try XCTUnwrap(
            strings["planBuilder.rationale.cardio.gentle"] as? [String: Any], "Schluessel fehlt")
        let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
        for language in ["de", "en", "tr"] {
            let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
            XCTAssertFalse((unit?["value"] as? String ?? "").isEmpty, language)
        }
    }
}
