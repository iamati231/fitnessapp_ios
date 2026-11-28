#if canImport(SwiftData)
import XCTest
import SwiftData
import ZIPFoundation
@testable import DeltiqData
import DeltiqCore

/// Audit-Fund (Modul Export/Import/Backup): `DataExportService.makeFilesSnapshot`
/// holte `DailyMealPlan`/`PlannedMealAssignment` nirgends — beide fehlten
/// komplett im Export, obwohl es echte, vom Nutzer kuratierte Daten sind.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DataExportServiceMealPlanTests: XCTestCase {

    func testExportIncludesDailyMealPlanAndPlannedMealAssignment() throws {
        let schema = Schema(AppSchema.types)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext

        let plan = DailyMealPlan(date: Date(timeIntervalSince1970: 1_750_000_000), generatorWarning: "zu wenig Protein")
        plan.isManuallyAdjusted = true
        context.insert(plan)
        let assignment = PlannedMealAssignment(recipeID: "recipe-42", mealType: .lunch, portionMultiplier: 1.5)
        assignment.plan = plan
        context.insert(assignment)

        let bundle = try DataExportService.makeExport(context: context)

        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        try bundle.data.write(to: zipURL)
        let extractDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.unzipItem(at: zipURL, to: extractDir)

        let plansCSV = try String(contentsOf: extractDir.appendingPathComponent("daily_meal_plans.csv"), encoding: .utf8)
        XCTAssertTrue(plansCSV.contains("zu wenig Protein"))
        XCTAssertTrue(plansCSV.contains("true"))

        let assignmentsCSV = try String(contentsOf: extractDir.appendingPathComponent("planned_meal_assignments.csv"), encoding: .utf8)
        XCTAssertTrue(assignmentsCSV.contains("recipe-42"))
        XCTAssertTrue(assignmentsCSV.contains("lunch"))
        XCTAssertTrue(assignmentsCSV.contains("1.5"))

        try? FileManager.default.removeItem(at: zipURL)
        try? FileManager.default.removeItem(at: extractDir)
    }
}
#endif
