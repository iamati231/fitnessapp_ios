import XCTest

/// Audit-Fund: `importMealItems`s Dedup-Key wurde fuer die eingehende CSV-Zeile
/// mit dem ROHEN `row["unit"]`-Text gebildet, aber fuer bestehende Eintraege mit
/// dem bereits normalisierten `i.unitRaw` (immer ein gueltiger `FoodUnit`-
/// Rohwert). Ein nicht-kanonischer Rohwert (altes Locale-Kuerzel, Tippfehler)
/// erzeugte dadurch beim Reimport desselben Backups einen anderen Key als beim
/// ersten Import - die Dublette wurde nicht erkannt, der Eintrag doppelt
/// angelegt. Fix: der Key fuer die eingehende Zeile wird jetzt mit dem bereits
/// normalisierten `unit.rawValue` gebildet (`FoodUnit(rawValue:) ?? .gram`
/// laeuft VOR der Key-Berechnung, nicht danach).
///
/// `importMealItems` ist `private static` - Quelltext-Pruefung statt eines
/// vollen ZIP-Roundtrip-Tests, da ein normaler Export nie einen
/// nicht-kanonischen Unit-Rohwert erzeugt (nur ein fremdes/aelteres Tool oder
/// eine handeditierte Datei kann das).
final class DataImportMealItemsUnitKeyTests: XCTestCase {
    private var source: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // this file
                .deletingLastPathComponent() // DeltiqDataTests
                .deletingLastPathComponent() // Tests
                .appendingPathComponent("Sources/DeltiqData/Export/DataImportService.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testDupKeyUsesNormalizedUnitNotRawCSVValue() throws {
        let source = try source
        guard let funcStart = source.range(of: "private static func importMealItems(") else {
            return XCTFail("importMealItems not found")
        }
        guard let funcEnd = source.range(of: "// MARK: - OFF-01", range: funcStart.upperBound..<source.endIndex) else {
            return XCTFail("end of importMealItems not found")
        }
        let body = source[funcStart.upperBound..<funcEnd.lowerBound]

        guard let unitLine = body.range(of: "let unit = FoodUnit(rawValue: row[\"unit\"]) ?? .gram") else {
            return XCTFail("unit normalization line not found inside importMealItems")
        }
        guard let dupKeyLine = body.range(of: "let dupKey = key(") else {
            return XCTFail("dupKey computation not found inside importMealItems")
        }
        XCTAssertTrue(
            unitLine.upperBound <= dupKeyLine.lowerBound,
            "unit must be normalized (FoodUnit(rawValue:) ?? .gram) BEFORE the dedup key is computed, "
                + "otherwise the key for the incoming row uses the raw CSV text while existing rows' keys "
                + "use the already-normalized FoodUnit.rawValue, and a non-canonical unit value breaks "
                + "dedup on reimport"
        )

        let dupKeyStatementEnd = body.index(dupKeyLine.lowerBound, offsetBy: 200, limitedBy: body.endIndex) ?? body.endIndex
        let dupKeyStatement = body[dupKeyLine.lowerBound..<dupKeyStatementEnd]
        XCTAssertTrue(
            dupKeyStatement.contains("unit: unit.rawValue"),
            "dupKey must be built from the normalized unit.rawValue, not the raw CSV text (unitRaw/row[\"unit\"])"
        )
    }
}
