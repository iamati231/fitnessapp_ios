import XCTest
@testable import DeltiqCore

/// S8-01: Die Essensplan-Tabellen wurden exportiert, aber nie gelesen.
final class MealPlanCSVTests: XCTestCase {

    /// Mitternacht in Berlin - in UTC kein Tagesbeginn, so wie nach einem Zeitzonenwechsel.
    private func january(_ day: Int) -> Date {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return berlin.date(from: DateComponents(year: 2026, month: 1, day: day))!
    }

    private let plans = "id,date_utc,generator_warning,is_manually_adjusted\r\n"
        + "P1,2026-01-09T23:00:00.000Z,zu wenig Protein,true\r\n"
        + "P2,2026-01-10T23:00:00.000Z,,false\r\n"
        + "P3,,,false\r\n"

    func testPlanRowsKeepTheStoredInstant() throws {
        let result = MealPlanCSV.planRows(try CSVReader(plans), occupied: [])

        XCTAssertEqual(result.rows, [
            MealPlanCSV.PlanRow(
                exportID: "P1", date: january(10),
                generatorWarning: "zu wenig Protein", isManuallyAdjusted: true),
            MealPlanCSV.PlanRow(
                exportID: "P2", date: january(11), generatorWarning: nil, isManuallyAdjusted: false)
        ])
        XCTAssertEqual(result.issues.map(\.line), [4])
    }

    func testPlanThatAlreadyHasMealsIsSkipped() throws {
        for zone in ["Europe/Berlin", "Europe/Istanbul"] {
            let result = MealPlanCSV.planRows(
                try CSVReader(plans), occupied: [2026_01_10], timeZone: try XCTUnwrap(TimeZone(identifier: zone)))

            XCTAssertEqual(result.rows.map(\.exportID), ["P2"], zone)
            XCTAssertEqual(result.skipped, 1, zone)
        }
    }

    /// Aus genau diesem Zeitpunkt liest die App den Tag - Schreiben und Lesen dürfen ihn nicht ändern.
    func testStoredInstantSurvivesWriterAndReader() throws {
        var writer = CSVWriter(headers: ["id", "date_utc"])
        writer.appendRow(["P1", CSVWriter.iso8601(january(10))])
        let text = try XCTUnwrap(String(data: writer.data(), encoding: .utf8))

        XCTAssertEqual(MealPlanCSV.planRows(try CSVReader(text), occupied: []).rows.map(\.date), [january(10)])
    }

    func testMealRowsAreValidated() throws {
        let csv = "id,plan_id,recipe_id,meal_type,portion_multiplier\r\n"
            + "A,P1,r1,lunch,1.50\r\n"
            + "B,P1,,lunch,1.00\r\n"
            + "C,P1,r2,brunch,2.00\r\n"
            + "D,P1,r3,dinner,-1\r\n"
            + "E,P1,r4,dinner,nan\r\n"
        let result = MealPlanCSV.mealRows(try CSVReader(csv))

        XCTAssertEqual(result.rows, [
            MealPlanCSV.MealRow(planExportID: "P1", recipeID: "r1", mealType: .lunch, portionMultiplier: 1.5),
            MealPlanCSV.MealRow(planExportID: "P1", recipeID: "r2", mealType: .snack, portionMultiplier: 2)
        ])
        XCTAssertEqual(result.issues.map(\.line), [3, 5, 6])
    }
}
