#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Review AN1-08: Eigene und importierte Lebensmittel lassen sich bearbeiten, und der Strichcode
/// eines Imports ueberlebt Sicherung und Wiederherstellung.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class FoodCatalogEntryUpdateTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    private func makeEntry() -> FoodCatalogEntry {
        FoodCatalogEntry(displayName: "Joghurt", source: .onlineImported, category: .other,
                         kcalPer100g: 60, proteinPer100g: 4, carbsPer100g: 5, fatPer100g: 3)
    }

    func testUpdateKeepsUnknownValuesUnknownAndIgnoresZeroAmounts() {
        let entry = makeEntry()
        entry.update(displayName: "Joghurt natur",
                     nutrients: NutrientValues(kcal: 62, proteinG: nil, carbsG: 5, fatG: 3.5),
                     pieceWeightGrams: 0, densityGramsPerMl: 1.0)

        XCTAssertEqual(entry.displayName, "Joghurt natur")
        XCTAssertEqual(entry.nutrientsPer100g.kcal.value, 62)
        XCTAssertTrue(entry.nutrientsPer100g.proteinG.isUnknown)
        XCTAssertNil(entry.pieceWeightGrams)
        XCTAssertEqual(entry.densityGramsPerMl, 1.0)
    }

    func testProductCodeSurvivesBackupAndRestore() async throws {
        let source = try makeContainer()
        let entry = makeEntry()
        entry.productCode = "4000000000000"
        source.mainContext.insert(entry)
        try source.mainContext.save()

        let bundle = try DataExportService.makeExport(context: source.mainContext)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(zipData: bundle.data, context: target.mainContext, strategy: .appendOnly)

        let imported = try target.mainContext.fetch(FetchDescriptor<FoodCatalogEntry>())
        XCTAssertEqual(imported.first?.productCode, "4000000000000")
    }
}
#endif
