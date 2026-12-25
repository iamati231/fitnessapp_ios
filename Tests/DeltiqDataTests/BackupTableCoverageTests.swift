import XCTest

/// S8-01 / S12-02: Export und Import liefen auseinander. Quelltext-Prüfung
/// (Muster wie `DataImportSettingsAtomicityTests`), damit das auch ohne
/// SwiftData auffällt.
final class BackupTableCoverageTests: XCTestCase {

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testEveryExportedTableIsReadByTheImporter() throws {
        let export = try source("Sources/DeltiqData/Export/DataExportService.swift")
        let importer = try source("Sources/DeltiqData/Export/DataImportService.swift")
        let tables = export.components(separatedBy: "files.append((\"").dropFirst()
            .compactMap { $0.components(separatedBy: "\"").first }

        XCTAssertGreaterThan(tables.count, 15)
        for table in tables {
            XCTAssertTrue(importer.contains("files[\"\(table)\"]"), "\(table) wird exportiert, aber nie importiert")
        }
    }

    /// Nach dem Zurückspielen muss ein Essensplan derselbe sein wie vorher.
    func testMealPlanValuesAreNotAlteredByTheBackup() throws {
        let export = try source("Sources/DeltiqData/Export/DataExportService.swift")
        let importer = try source("Sources/DeltiqData/Export/DataImportService.swift")

        // Zielskalierte Portionen haben viele Nachkommastellen, `CSVWriter.decimal` schneidet nach zwei ab.
        XCTAssertTrue(export.contains("String(a.portionMultiplier)"))
        // Der Init von DailyMealPlan rundet auf die jetzige Zeitzone - der Zeitpunkt muss danach gesetzt werden.
        XCTAssertTrue(importer.contains("plan.date = row.date"))
    }

    func testNutritionFiltersAreExportedAndKeptAcrossTheWipe() throws {
        let export = try source("Sources/DeltiqData/Export/DataExportService.swift")
        let importer = try source("Sources/DeltiqData/Export/DataImportService.swift")

        XCTAssertTrue(export.contains("NutritionFilterFields.csvHeaders"))
        XCTAssertTrue(export.contains("nutritionFilterFields.csvCells"))
        XCTAssertTrue(importer.contains("NutritionFilterFields.afterImport("))
        guard let capture = importer.range(of: "let previousFilters"),
              let wipe = importer.range(of: "try wipeAllUserData(context: context)") else {
            return XCTFail("Filter müssen vor dem Wipe gemerkt werden")
        }
        XCTAssertLessThan(capture.lowerBound, wipe.lowerBound)
    }
}
