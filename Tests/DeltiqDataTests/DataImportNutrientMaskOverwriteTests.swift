#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Audit-Fund: `importCustomFoodCatalog` berechnete `entry.knownNutrientMaskRaw`
/// korrekt aus den validierten kcal/protein/carbs/fat-Werten (via
/// `FoodCatalogEntry`s Init), ueberschrieb das Ergebnis danach aber wieder mit
/// der rohen `known_nutrients`-Spalte aus der CSV — jede Demotion eines
/// einzelnen Werts auf `.unknown` (z.B. durch einen negativen/korrupten
/// Rohwert) ging dadurch verloren.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DataImportNutrientMaskOverwriteTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    func testCorruptKcalValueDemotesOnlyTheKcalBitAfterRoundtrip() async throws {
        // 1) Quelle: ein Eintrag, dessen known_nutrients-Spalte "alle bekannt"
        //    behauptet, dessen kcal-Rohwert aber korrupt (negativ) ist - genau
        //    der Fall, den NutrientsImport.value beim Import auf .unknown
        //    demoten soll.
        let source = try makeContainer()
        let entry = FoodCatalogEntry(
            displayName: "Testriegel",
            source: .userCreated,
            category: .other,
            kcalPer100g: 250,
            proteinPer100g: 10,
            carbsPer100g: 30,
            fatPer100g: 5
        )
        XCTAssertEqual(entry.knownNutrientMaskRaw, KnownValue.allKnownMask, "Vorbedingung: Init liefert 'alle bekannt'")
        entry.kcalPer100g = -120 // simuliert einen korrupten Rohwert im Backup
        source.mainContext.insert(entry)
        try source.mainContext.save()

        let bundle = try DataExportService.makeExport(context: source.mainContext)

        // 2) In einen frischen Container importieren.
        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )
        XCTAssertEqual(result.errorRows, 0, "ein negativer kcal-Wert ist eine Demotion, kein RowError")

        let imported = try target.mainContext.fetch(FetchDescriptor<FoodCatalogEntry>())
        XCTAssertEqual(imported.count, 1)
        let maskRaw = try XCTUnwrap(imported.first).knownNutrientMaskRaw

        XCTAssertEqual(maskRaw & 1, 0, "kcal-Bit muss nach der Demotion AUS sein")
        XCTAssertEqual(maskRaw & 2, 2, "protein-Bit muss weiterhin AN sein")
        XCTAssertEqual(maskRaw & 4, 4, "carbs-Bit muss weiterhin AN sein")
        XCTAssertEqual(maskRaw & 8, 8, "fat-Bit muss weiterhin AN sein")
    }
}
#endif
