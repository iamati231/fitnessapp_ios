import XCTest
@testable import DeltiqCore

/// S12-02: Ernährungsform, Halal, Allergene und gesperrte Rezepte fehlten in der Sicherung.
final class NutritionFilterFieldsTests: XCTestCase {

    private let strict = NutritionFilterFields(
        dietaryStyleRaw: "vegan", requiresHalal: true,
        allergenExclusionsRaw: ["peanuts"], excludedRecipeIDsRaw: ["chicken_rice_bowl"]
    )

    // Von Hand geschrieben wie ein Export - eingefroren, nicht neu erzeugen.
    private let looseBackup = "id,meal_plan_dietary_style,meal_plan_requires_halal,meal_plan_allergen_exclusions,meal_plan_excluded_recipe_ids\r\nP,omnivor,false,lactose;nuts,\r\n"
    private let oldBackup = "id,birth_date\r\nP,1990-01-01T00:00:00.000Z\r\n"

    private func restored(_ csv: String, replacing: Bool) throws -> NutritionFilterFields {
        let row = try XCTUnwrap(try CSVReader(csv).rows().first)
        return NutritionFilterFields.afterImport(previous: strict, row: row, replacing: replacing)
    }

    func testCellsRoundTripThroughCSV() throws {
        var writer = CSVWriter(headers: NutritionFilterFields.csvHeaders)
        writer.appendRow(strict.csvCells)
        let row = try XCTUnwrap(try CSVReader(String(decoding: writer.data(), as: UTF8.self)).rows().first)

        XCTAssertEqual(NutritionFilterFields.afterImport(previous: nil, row: row, replacing: true), strict)
    }

    func testReplaceTakesTheBackupValues() throws {
        XCTAssertEqual(
            try restored(looseBackup, replacing: true),
            NutritionFilterFields(allergenExclusionsRaw: ["lactose", "nuts"])
        )
    }

    func testReplaceFromABackupWithoutTheColumnsKeepsTheCurrentFilters() throws {
        XCTAssertEqual(try restored(oldBackup, replacing: true), strict)
    }

    func testAppendNeverLoosensTheFilters() throws {
        XCTAssertEqual(
            try restored(looseBackup, replacing: false),
            NutritionFilterFields(
                dietaryStyleRaw: "vegan", requiresHalal: true,
                allergenExclusionsRaw: ["lactose", "nuts", "peanuts"],
                excludedRecipeIDsRaw: ["chicken_rice_bowl"]
            )
        )
    }

    func testUnreadableStyleAndHalalCellsDoNotResetThem() throws {
        XCTAssertEqual(
            try restored("id,meal_plan_dietary_style,meal_plan_requires_halal\r\nP,,\r\n", replacing: true),
            strict
        )
    }
}
