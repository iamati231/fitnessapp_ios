import XCTest
@testable import DeltiqCore

/// DEL-199: Roundtrip- und Parser-Tests für die CSV-Schicht.
///
/// Lektion aus DEL-188: der Grapheme-Cluster-Bug (`\r\n` als EIN Character)
/// hat einen kompletten Datenbestand als "0 rows" geparst und wäre von
/// JEDEM dieser Tests gefangen worden. Die CSV-Schicht ist der gefährlichste
/// Code der App (Restore-Pfad) — sie bleibt ab jetzt nicht mehr ungetestet.
final class CSVRoundtripTests: XCTestCase {

    // MARK: Roundtrip — Writer-Output muss durch den Reader zurückkommen

    func testSimpleRoundtrip() throws {
        var w = CSVWriter(headers: ["a", "b", "c"])
        w.appendRow(["1", "2", "3"])
        w.appendRow(["x", "y", "z"])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        XCTAssertEqual(reader.headers, ["a", "b", "c"])
        let rows = reader.rows()
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["a"], "1")
        XCTAssertEqual(rows[1]["c"], "z")
    }

    /// DER DEL-188-Regressions-Test: CRLF-Separator (Writer-Standard) muss
    /// als Record-Grenze erkannt werden — Grapheme-Cluster-Falle.
    func testCRLFRecordSeparationSurvivesRoundtrip() throws {
        var w = CSVWriter(headers: ["id", "value"])
        for i in 0..<50 {
            w.appendRow(["\(i)", "v\(i)"])
        }
        let text = String(data: w.data(), encoding: .utf8)!
        XCTAssertTrue(text.contains("\r\n"), "Writer muss RFC-4180-CRLF schreiben")
        let reader = try CSVReader(text)
        XCTAssertEqual(reader.headers.count, 2, "Header darf nicht das ganze File verschlucken")
        XCTAssertEqual(reader.rows().count, 50)
    }

    func testQuotedFieldsWithCommasQuotesAndNewlines() throws {
        var w = CSVWriter(headers: ["name", "note"])
        w.appendRow(["a,b", "Zeile1\nZeile2"])
        w.appendRow(["sagt \"hi\"", "tab\there"])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        let rows = reader.rows()
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["name"], "a,b")
        XCTAssertEqual(rows[0]["note"], "Zeile1\nZeile2")
        XCTAssertEqual(rows[1]["name"], "sagt \"hi\"")
    }

    /// Review DA-14: ein Anfuehrungszeichen mitten im Feld (von Hand bearbeitet)
    /// zog alle folgenden Zeilen in ein einziges Feld.
    func testStrayQuoteInsideAFieldDoesNotSwallowTheFollowingRows() throws {
        let reader = try CSVReader("id,name\r\n1,20\" Scheibe\r\n2,Bank\r\n")

        XCTAssertEqual(reader.rows().map { $0["name"] }, ["20\" Scheibe", "Bank"])
    }

    func testQuoteAfterLeadingSpaceStillOpensAQuotedField() throws {
        let reader = try CSVReader("id,name\n1, \"Bank, flach\"\n")

        XCTAssertEqual(reader.rows().map { $0["name"] }, [" Bank, flach"])
    }

    /// Bugfix (Audit): `lineNumber` darf nicht einfach `idx + 2` sein — eine
    /// in Anführungszeichen eingebettete echte Zeilenumbruch verschiebt jede
    /// NACHFOLGENDE Zeile um die Anzahl zusätzlicher physischer Zeilen, nicht
    /// nur um 1. Row 0 ("a,b") steht physisch auf Zeile 2-3 (2 Zeilen wegen
    /// des eingebetteten `\n` im Note-Feld), Row 1 muss also auf Zeile 4
    /// stehen, nicht auf der von `idx + 2` fälschlich berechneten Zeile 3.
    func testLineNumberAccountsForEmbeddedNewlineInEarlierRow() throws {
        var w = CSVWriter(headers: ["name", "note"])
        w.appendRow(["a,b", "Zeile1\nZeile2"])
        w.appendRow(["sagt \"hi\"", "tab\there"])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        let rows = reader.rows()
        XCTAssertEqual(rows[0].lineNumber, 2)
        XCTAssertEqual(rows[1].lineNumber, 4, "Zeile nach einem mehrzeiligen Feld muss die echte physische Zeile zeigen")
    }

    func testLineNumberIsUnaffectedWhenNoFieldHasEmbeddedNewlines() throws {
        var w = CSVWriter(headers: ["a", "b"])
        w.appendRow(["1", "2"])
        w.appendRow(["3", "4"])
        w.appendRow(["5", "6"])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        let rows = reader.rows()
        XCTAssertEqual(rows.map(\.lineNumber), [2, 3, 4])
    }

    func testUmlautsEmojiAndTurkishCharacters() throws {
        var w = CSVWriter(headers: ["text"])
        w.appendRow(["Kreuzheben — über 100 kg 💪 ağırlık çalışması"])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        XCTAssertEqual(reader.rows()[0]["text"], "Kreuzheben — über 100 kg 💪 ağırlık çalışması")
    }

    func testEmptyAndNilFields() throws {
        var w = CSVWriter(headers: ["a", "b", "c"])
        w.appendRow([Optional("1"), nil, Optional("")])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        let row = reader.rows()[0]
        XCTAssertEqual(row["a"], "1")
        XCTAssertEqual(row["b"], "")
        XCTAssertEqual(row["c"], "")
    }

    // MARK: Reader-Toleranzen

    func testLFOnlyInput() throws {
        let reader = try CSVReader("a,b\n1,2\n3,4\n")
        XCTAssertEqual(reader.rows().count, 2)
    }

    func testBareCROnlyInput() throws {
        let reader = try CSVReader("a,b\r1,2\r3,4")
        XCTAssertEqual(reader.rows().count, 2)
    }

    func testHeaderOnlyFileHasZeroRows() throws {
        let reader = try CSVReader("a,b,c\r\n")
        XCTAssertEqual(reader.headers.count, 3)
        XCTAssertEqual(reader.rows().count, 0)
    }

    func testEmptyInputThrows() {
        XCTAssertThrowsError(try CSVReader(""))
    }

    func testShortRowsArePaddedLongRowsTruncated() throws {
        let reader = try CSVReader("a,b,c\r\n1\r\n1,2,3,4\r\n")
        let rows = reader.rows()
        XCTAssertEqual(rows[0]["b"], "")     // padded
        XCTAssertEqual(rows[1]["c"], "3")    // truncated at header width
    }

    // MARK: Typed accessors

    func testISO8601DateRoundtrip() throws {
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        var w = CSVWriter(headers: ["d"])
        w.appendRow([CSVWriter.iso8601(date)])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        let parsed = reader.rows()[0].date("d")
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed!.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.001)
    }

    func testDecimalIsLocaleIndependent() throws {
        // CSVWriter.decimal MUSS "." schreiben, nie "," — sonst kollidiert
        // der Wert mit dem Feld-Separator auf DE-Geräten.
        XCTAssertEqual(CSVWriter.decimal(82.5), "82.50")
        let reader = try CSVReader("w\r\n82.50\r\n")
        XCTAssertEqual(reader.rows()[0].double("w"), 82.5)
    }

    /// Bugfix (Audit): `decimal` muss truncaten, nie runden — sonst
    /// ueberschreibt ein Export/Import-Roundtrip einen Wert kosmetisch nach
    /// oben, entgegen der projektweiten Truncate-Konvention (siehe
    /// `Double.truncated(to:)`).
    func testDecimalTruncatesInsteadOfRounding() {
        XCTAssertEqual(CSVWriter.decimal(23.995, fractionDigits: 2), "23.99")
        XCTAssertEqual(CSVWriter.decimal(15.869, fractionDigits: 2), "15.86")
    }

    func testBoolAccessor() throws {
        let reader = try CSVReader("a,b,c,d\r\ntrue,false,1,banana\r\n")
        let row = reader.rows()[0]
        XCTAssertEqual(row.bool("a"), true)
        XCTAssertEqual(row.bool("b"), false)
        XCTAssertEqual(row.bool("c"), true)
        XCTAssertNil(row.bool("d"))
    }

    // MARK: Altbestand — additive Spalten, die eine ÄLTERE CSV gar nicht kennt

    /// P9-Audit-Nachweis: eine Spalte, die in der Header-Zeile komplett
    /// FEHLT (echter Altbestand vor der Spalten-Einführung — nicht bloß ein
    /// LEERER Wert einer bekannten Spalte), muss sich für jeden typisierten
    /// Accessor exakt wie ein leerer Wert verhalten: `nil`, nie ein Crash,
    /// nie ein erratener Wert. Trägt die zahlreichen "additive Spalte,
    /// Altbestand liefert nil"-Kommentare in `DataImportService.swift`
    /// (`activated_at_utc`, `review_completed_at_utc`, `generator_input_raw`,
    /// …) erstmals auf Ebene des Parsers selbst nach, statt sich nur auf das
    /// `?? ""`-Subscript-Verhalten zu verlassen.
    func testMissingColumnEntirelyBehavesLikeAnEmptyValueForEveryTypedAccessor() throws {
        // Bewusst OHNE "activated_at_utc"/"review_completed_at_utc"-Spalte —
        // simuliert ein Backup von VOR deren Einführung.
        let reader = try CSVReader("id,name\r\n1,Plan A\r\n")
        let row = reader.rows()[0]
        XCTAssertEqual(row["activated_at_utc"], "", "Subscript auf unbekannte Spalte muss leer sein, nie crashen")
        XCTAssertNil(row.date("activated_at_utc"))
        XCTAssertNil(row.int("activated_at_utc"))
        XCTAssertNil(row.double("activated_at_utc"))
        XCTAssertNil(row.optionalString("activated_at_utc"))
        XCTAssertEqual(row.bool("activated_at_utc"), false, "bool() liefert fuer leer/fehlend false, nicht nil — wie fuer eine bekannte, aber leere Spalte")
    }

    // MARK: CSV-Formel-Injection (Audit)

    /// Bugfix (Audit): ein Feld, das mit `=`, `+`, `-` oder `@` beginnt,
    /// wird von Excel/Numbers beim Oeffnen als Formel interpretiert statt
    /// als Text angezeigt — z.B. ein Custom-Uebungsname "=1+1" oder ein
    /// Feld aus einem importierten, von jemand anderem erhaltenen Backup.
    /// Ein fuehrendes `'` neutralisiert das (OWASP-CSV-Injection-
    /// Standardmitigation), ohne den Wert inhaltlich zu veraendern.
    ///
    /// Bugfix (Audit, CSVReader.unshieldFormula): der Writer shieldet, aber
    /// bis zu diesem Fix hatte der Reader keine Umkehrung — ein reiner
    /// Schreib-Lese-Roundtrip (wie jeder andere Test in dieser Datei)
    /// lieferte die rohe Wire-Form inklusive fuehrendem "'" zurueck statt
    /// des urspruenglichen Werts. Diese Datei prueft Roundtrips (siehe
    /// Klassenkommentar), daher prueft dieser Test jetzt BEIDE Haelften:
    /// den rohen CSV-Text auf das Shielding (Schreib-Seite), und den
    /// zurueckgelesenen Wert auf den unveraenderten Originalwert
    /// (Lese-Seite).
    func testFormulaInjectionTriggerCharactersGetApostropheShielded() throws {
        var w = CSVWriter(headers: ["name"])
        w.appendRow(["=1+1"])
        w.appendRow(["+1 Satz zusaetzlich"])
        w.appendRow(["-1 Rep Max Versuch"])
        w.appendRow(["@mentioned"])
        let csvText = String(data: w.data(), encoding: .utf8)!
        XCTAssertTrue(csvText.contains("'=1+1"), "Writer muss das Formel-Trigger-Zeichen shielden")
        XCTAssertTrue(csvText.contains("'+1 Satz zusaetzlich"))
        XCTAssertTrue(csvText.contains("'-1 Rep Max Versuch"))
        XCTAssertTrue(csvText.contains("'@mentioned"))

        let reader = try CSVReader(csvText)
        let rows = reader.rows()
        XCTAssertEqual(rows[0]["name"], "=1+1", "Reader muss das Shielding wieder aufheben, sonst bricht der Roundtrip")
        XCTAssertEqual(rows[1]["name"], "+1 Satz zusaetzlich")
        XCTAssertEqual(rows[2]["name"], "-1 Rep Max Versuch")
        XCTAssertEqual(rows[3]["name"], "@mentioned")
    }

    /// Die Mitigation darf echte negative Zahlen (z.B. ein RIR-Override
    /// "-1" oder ein negativer Progression-Step) nicht in Text verwandeln —
    /// sonst kann Excel die Spalte nicht mehr summieren/sortieren. Ein
    /// fuehrendes Vorzeichen ist nur gefaehrlich, wenn der Rest NICHT rein
    /// numerisch ist.
    func testPlainNegativeNumberIsNotShielded() throws {
        var w = CSVWriter(headers: ["delta"])
        w.appendRow([CSVWriter.decimal(-5.0)])
        w.appendRow(["-1"])
        let reader = try CSVReader(String(data: w.data(), encoding: .utf8)!)
        let rows = reader.rows()
        XCTAssertEqual(rows[0]["delta"], "-5.00")
        XCTAssertEqual(rows[1]["delta"], "-1")
    }

    /// Bugfix (Audit, CI-Regression): ein alleinstehendes Trigger-Zeichen
    /// (z.B. ein Platzhalter-"-" in ForTime/PeriodicCheckIn-Notizen) darf
    /// NICHT geshielded werden — Excel braucht Operator UND Operand, um
    /// ueberhaupt etwas auszuwerten; ein einzelnes Zeichen zeigt sich nur
    /// selbst. Mehr als 1 Zeichen ohne gueltige Zahl bleibt weiterhin
    /// geschuetzt.
    func testLoneTriggerCharacterIsNotShielded() {
        XCTAssertEqual(CSVWriter.escape("-"), "-")
        XCTAssertEqual(CSVWriter.escape("="), "=")
        XCTAssertEqual(CSVWriter.escape("+"), "+")
        XCTAssertEqual(CSVWriter.escape("@"), "@")
        XCTAssertEqual(CSVWriter.escape("-1+1"), "'-1+1", "mehr als 1 Zeichen UND keine gueltige Zahl muss weiterhin geshieldet werden")
    }
}
