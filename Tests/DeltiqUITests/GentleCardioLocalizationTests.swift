import Foundation
import XCTest

/// Katalog-Texte zum entschaerften Ausdauerteil.
final class GentleCardioLocalizationTests: XCTestCase {

    /// Der Schluessel steckt in `ExerciseSpec.coachingRationale` ("key:...") und wird erst zur Laufzeit aufgeloest - der
    /// Paritaetstest sieht ihn im Quelltext nicht.
    func testTheGentleCardioRationaleIsTranslated() throws {
        for language in ["de", "en", "tr"] {
            XCTAssertFalse(try value("planBuilder.rationale.cardio.gentle", language).isEmpty, language)
        }
    }

    /// Unter sanften Baendern werden Laeufe umgeschrieben: "unveraendert" darf nur noch von Kraftuebungen die Rede sein.
    func testTheBaselineDosingSentenceOnlySpeaksOfStrengthExercises() throws {
        let phrases = ["de": "anderen Kraftübungen", "en": "other strength exercises", "tr": "Diğer tüm kuvvet egzersizleri"]
        for (language, phrase) in phrases {
            XCTAssertTrue(try value("plan.dosing.baseline", language).contains(phrase), language)
        }
    }

    private func value(_ key: String, _ language: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        let entry = try XCTUnwrap(strings[key] as? [String: Any], "Schluessel fehlt: \(key)")
        let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
        let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
        return try XCTUnwrap(unit?["value"] as? String, "\(key)/\(language)")
    }
}
