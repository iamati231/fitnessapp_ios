import XCTest

/// Qualitaetsaudit (Modul UI-Reste): `measurement.history.older` wurde in
/// `ProgressOverviewView.historySection` ueber `String(localized:)` geladen und
/// "%lld" dann per `replacingOccurrences(of:with:)` manuell durch die Zahl
/// ersetzt, statt `String.localizedStringWithFormat` zu nutzen (korrektes
/// Muster, siehe `muscle.progress.sets.label`). Der Catalog-Eintrag selbst
/// hatte dazu nur einen flachen `stringUnit` statt `plural.one`/`.other`
/// -Varianten — dadurch zeigte z.B. eine einzelne ausgeblendete Messung
/// "1 measurements hidden" statt "1 measurement hidden". Gleicher Grund wie in
/// `FoodCatalogLocalizationTests`: `swift test` kompiliert `Localizable.xcstrings`
/// nicht wie ein echter Xcode-Build, `String(localized:bundle:)` liefert dadurch
/// nur den rohen Key zurueck - dieser Test parst den Catalog deshalb direkt
/// statt zur Laufzeit aufzuloesen.
final class MeasurementHistoryOlderLocalizationTests: XCTestCase {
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

    func testHistoryOlderHintHasDistinctSingularAndPluralFormsForDeAndEn() throws {
        let strings = try catalogStrings()
        for languageCode in ["de", "en"] {
            let one = try XCTUnwrap(
                pluralVariant(strings, key: "measurement.history.older", languageCode: languageCode, form: "one"),
                "measurement.history.older fehlt eine 'one'-Variante fuer \(languageCode)"
            )
            let other = try XCTUnwrap(
                pluralVariant(strings, key: "measurement.history.older", languageCode: languageCode, form: "other"),
                "measurement.history.older fehlt eine 'other'-Variante fuer \(languageCode)"
            )
            XCTAssertNotEqual(one, other,
                "Singular/Plural muessen sich unterscheiden (\(languageCode)), sonst zeigt '1' weiterhin die falsche Form")
            XCTAssertTrue(one.contains("%lld") && other.contains("%lld"),
                "Beide Formen muessen den %lld-Platzhalter fuer String.localizedStringWithFormat behalten")
        }
    }

    func testHistoryOlderHintTurkishVariantIsGrammaticallyInvariantByDesign() throws {
        // Tuerkisch flektiert Substantive nach Zahlwoertern nicht - beide
        // Formen sind bewusst identisch, gleiches Muster wie
        // muscle.progress.sets.label' tr-Eintrag.
        let strings = try catalogStrings()
        let one = try XCTUnwrap(pluralVariant(strings, key: "measurement.history.older", languageCode: "tr", form: "one"))
        let other = try XCTUnwrap(pluralVariant(strings, key: "measurement.history.older", languageCode: "tr", form: "other"))
        XCTAssertEqual(one, other)
        XCTAssertEqual(one, "En eski %lld ölçüm gizlendi.")
    }
}
