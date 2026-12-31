import XCTest

/// Audit-Fund: `importProfile`/`importGear`/`importCustomExercises`/`importPlans`
/// fingen einen kompletten `CSVReader`-Parse-Fehlschlag mit
/// `catch { return (0, 0, []) }` ab — ein leeres `errors`-Array war dadurch
/// ununterscheidbar vom Fall "Datei war im Original-Export leer". Fix: der
/// Catch-Zweig liefert jetzt einen synthetischen `RowError`, der den
/// Totalausfall der Datei dokumentiert.
///
/// Die vier betroffenen Funktionen sind `private static` ohne DI-Seam fuer
/// einen echten `CSVReader`-Fehlschlag, daher Quelltext-Pruefung statt eines
/// behavioralen Tests (gleiches Muster wie `DataImportSettingsAtomicityTests`).
final class DataImportTotalParseFailureTests: XCTestCase {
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

    private func catchBlock(after marker: String, in source: String) throws -> Substring {
        guard let funcRange = source.range(of: marker) else {
            XCTFail("\(marker) not found")
            return Substring("")
        }
        guard let catchRange = source.range(of: "do { reader = try CSVReader(text) } catch { return",
                                             range: funcRange.upperBound..<source.endIndex) else {
            XCTFail("catch block for \(marker) not found")
            return Substring("")
        }
        guard let lineEnd = source.range(of: "\n", range: catchRange.lowerBound..<source.endIndex) else {
            XCTFail("end of catch line for \(marker) not found")
            return Substring("")
        }
        return source[catchRange.lowerBound..<lineEnd.lowerBound]
    }

    /// Review DA-10: galt nur fuer vier Leser; etwa eine Trainingsdatei mit
    /// fremder Zeichenkodierung verschwand ohne jede Meldung.
    func testNoReaderSwallowsATotalParseFailure() throws {
        let source = try source
        XCTAssertFalse(source.contains("catch { return (0, 0, []) }"))
        XCTAssertGreaterThan(source.components(separatedBy: "try CSVReader(text)").count, 17)
    }

    func testTotalCSVParseFailureProducesARowErrorInsteadOfAnEmptyArray() throws {
        let source = try source
        let markers = [
            "private static func importProfile(csv: Data, context: ModelContext)",
            "private static func importGear(",
            "private static func importCustomExercises(",
            "private static func importPlans(",
        ]
        for marker in markers {
            let line = try catchBlock(after: marker, in: source)
            XCTAssertFalse(line.contains("return (0, 0, [])"),
                           "\(marker): a total CSV parse failure must not return an empty errors array")
            XCTAssertTrue(line.contains("RowError") || line.contains(".init(line:"),
                          "\(marker): a total CSV parse failure must produce a RowError documenting the failure")
        }
    }
}
