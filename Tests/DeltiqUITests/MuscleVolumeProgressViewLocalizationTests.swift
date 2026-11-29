import XCTest

/// Qualitaetsaudit (Modul UI-Reste): `muscle.progress.sets.label` wurde ueber
/// `String.localizedStringWithFormat(NSLocalizedString(...), count)` aufgeloest
/// (korrektes Muster, siehe `progress.review.measurements`), der Catalog-Eintrag
/// selbst hatte aber nur einen flachen `stringUnit` statt `plural.one`/`.other`
/// -Varianten — dadurch zeigte z.B. eine einzelne Satzzahl pro Muskel "1 sets"
/// statt "1 set". Gleicher Grund wie in `FoodCatalogLocalizationTests`: `swift
/// test` kompiliert `Localizable.xcstrings` nicht wie ein echter Xcode-Build,
/// `String(localized:bundle:)` liefert dadurch nur den rohen Key zurueck -
/// dieser Test parst den Catalog deshalb direkt statt zur Laufzeit aufzuloesen.
final class MuscleVolumeProgressViewLocalizationTests: XCTestCase {
    private var xcstringsURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings")
    }

    private func catalogStrings() throws -> [String: Any] {
        let data = try Data(contentsOf: xcstringsURL)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(root["strings"] as? [String: Any])
    }

    private func pluralVariant(
        _ strings: [String: Any], key: String, languageCode: String, form: String
    ) -> String? {
        guard let entry = strings[key] as? [String: Any],
              let localizations = entry["localizations"] as? [String: Any],
              let localization = localizations[languageCode] as? [String: Any],
              let variations = localization["variations"] as? [String: Any],
              let plural = variations["plural"] as? [String: Any],
              let variant = plural[form] as? [String: Any],
              let stringUnit = variant["stringUnit"] as? [String: Any]
        else { return nil }
        return stringUnit["value"] as? String
    }

    func testSetsLabelHasDistinctSingularAndPluralFormsForDeAndEn() throws {
        let strings = try catalogStrings()
        for languageCode in ["de", "en"] {
            let one = try XCTUnwrap(
                pluralVariant(strings, key: "muscle.progress.sets.label", languageCode: languageCode, form: "one"),
                "muscle.progress.sets.label fehlt eine 'one'-Variante fuer \(languageCode)"
            )
            let other = try XCTUnwrap(
                pluralVariant(strings, key: "muscle.progress.sets.label", languageCode: languageCode, form: "other"),
                "muscle.progress.sets.label fehlt eine 'other'-Variante fuer \(languageCode)"
            )
            XCTAssertNotEqual(one, other,
                "Singular/Plural muessen sich unterscheiden (\(languageCode)), sonst zeigt '1' weiterhin die falsche Form")
        }
    }

    func testSetsLabelTurkishVariantIsGrammaticallyInvariantByDesign() throws {
        // Tuerkisch flektiert Substantive nach Zahlwoertern nicht - beide
        // Formen sind bewusst identisch, gleiches Muster wie
        // progress.review.measurements' tr-Eintrag.
        let strings = try catalogStrings()
        let one = try XCTUnwrap(pluralVariant(strings, key: "muscle.progress.sets.label", languageCode: "tr", form: "one"))
        let other = try XCTUnwrap(pluralVariant(strings, key: "muscle.progress.sets.label", languageCode: "tr", form: "other"))
        XCTAssertEqual(one, other)
        XCTAssertEqual(one, "%lld set")
    }
}
