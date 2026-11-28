import XCTest

/// Modul-6-Audit: `DataImportService.runImport` wandte `settings.csv`
/// (UserDefaults-Schreiben ueber `SettingsPortability.apply`, sofort und
/// ungepuffert) bisher als Tick Nr. 2 von 16 an — lange BEVOR das einzige
/// `context.save()` lief, das laut eigenem Kommentar "Wipe und Merge atomisch
/// committet". Schlug irgendetwas DANACH fehl (allen voran `context.save()`
/// selbst), blieb der SwiftData-Teil unveraendert auf dem alten Stand, waehrend
/// die App-Einstellungen (Einheiten, Erinnerungen, Theme) bereits dauerhaft auf
/// den Backup-Stand umgeschrieben waren — ein inkonsistenter Mischzustand.
///
/// `runImport` ist `@MainActor private static` ohne DI-Seam fuer einen echten
/// `ModelContext.save()`-Fehlschlag (gleiches Problem wie bei den SwiftUI-
/// Editoren, siehe `BodyDataEditorRollbackTests`), daher Quelltext-Pruefung der
/// Reihenfolge statt eines echten Fehlschlag-Tests.
final class DataImportSettingsAtomicityTests: XCTestCase {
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

    func testSettingsImportRunsAfterContextSaveNotBeforeIt() throws {
        let source = try source
        // Die praezise, zeilenverankerte Suche (statt eines blossen
        // Substring-Matches) ist noetig, weil der Doc-Kommentar direkt
        // darueber den Ausdruck selbst in Backticks als Prosa erwaehnt
        // ("...das fruehere `try context.save()` direkt...") - ein
        // einfacher `range(of: "try context.save()")` faende faelschlich
        // diese Kommentarzeile statt der echten Anweisung.
        guard let saveLine = source.range(of: "\n        try context.save()\n") else {
            return XCTFail("the context.save() call was not found as a standalone statement")
        }
        guard let settingsTickLine = source.range(of: "try await tick(\"settings.csv\") {") else {
            return XCTFail("the settings.csv tick was not found")
        }
        XCTAssertTrue(
            saveLine.upperBound <= settingsTickLine.lowerBound,
            "settings.csv must be applied to UserDefaults AFTER context.save() succeeds, not before it - "
                + "otherwise a later failure (chiefly context.save() itself) leaves UserDefaults already "
                + "overwritten with the backup's values while the SwiftData side stays on the old state"
        )
    }

    /// Audit-Fund: `importSettings` war die einzige von 16 Import-Funktionen
    /// ohne Fehler-Kanal (`(Int, Int)` statt `(Int, Int, [RowError])`) - ein
    /// komplett unparsebares settings.csv lieferte kommentarlos `(0, 0)`
    /// zurueck, ununterscheidbar von "Backup enthielt bewusst keine
    /// Settings". `private`, keine DI-Seam -> Quelltext-Pruefung wie oben.
    func testImportSettingsHasErrorChannelAndReportsUnreadableFile() throws {
        let source = try source
        guard let signatureRange = source.range(of: "private static func importSettings(csv: Data) -> ") else {
            return XCTFail("importSettings signature not found")
        }
        let signatureTail = source[signatureRange.upperBound..<source.index(signatureRange.upperBound, offsetBy: 40)]
        XCTAssertTrue(
            signatureTail.hasPrefix("(Int, Int, [RowError])"),
            "importSettings must return an errors array like every other importer, not just (Int, Int)"
        )

        guard let bodyEnd = source.range(of: "\n    }", range: signatureRange.upperBound..<source.endIndex) else {
            return XCTFail("end of importSettings body not found")
        }
        let body = source[signatureRange.upperBound..<bodyEnd.lowerBound]
        XCTAssertFalse(
            body.contains("return (0, 0)"),
            "an unreadable settings.csv must report a RowError, not silently return (0, 0) like a legitimately empty file"
        )

        guard let tickRange = source.range(of: "try await tick(\"settings.csv\") {") else {
            return XCTFail("settings.csv tick not found")
        }
        guard let tickBodyEnd = source.range(of: "\n        }", range: tickRange.upperBound..<source.endIndex) else {
            return XCTFail("end of settings.csv tick not found")
        }
        let tickBody = source[tickRange.upperBound..<tickBodyEnd.lowerBound]
        XCTAssertTrue(
            tickBody.contains("errorBuffer.append(file: \"settings.csv\""),
            "the settings.csv tick must forward its errors into errorBuffer like every other file"
        )
    }
}
