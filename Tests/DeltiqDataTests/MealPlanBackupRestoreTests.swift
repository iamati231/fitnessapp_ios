#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore
import ZIPFoundation

/// S8-01 / S12-02: Essenspläne und Ernährungsfilter müssen Sichern und Zurückspielen überstehen.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class MealPlanBackupRestoreTests: XCTestCase {

    private let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))

    private let filters = NutritionFilterFields(
        dietaryStyleRaw: "vegan", requiresHalal: true,
        allergenExclusionsRaw: ["peanuts"], excludedRecipeIDsRaw: ["r1"]
    )

    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: Schema(AppSchema.types), configurations: config)
    }

    @discardableResult
    private func addProfile(to context: ModelContext) -> UserBodyProfile {
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 172, profile: .male)
        context.insert(profile)
        return profile
    }

    @discardableResult
    private func addPlan(to context: ModelContext, recipeIDs: [String], portion: Double = 1.0) -> DailyMealPlan {
        let plan = DailyMealPlan(date: day)
        context.insert(plan)
        for recipeID in recipeIDs {
            let assignment = PlannedMealAssignment(recipeID: recipeID, mealType: .lunch, portionMultiplier: portion)
            context.insert(assignment)
            assignment.plan = plan
        }
        return plan
    }

    private func meals(in context: ModelContext) throws -> [String] {
        try context.fetch(FetchDescriptor<PlannedMealAssignment>()).map(\.recipeID).sorted()
    }

    private func filterFields(in context: ModelContext) throws -> [NutritionFilterFields] {
        try context.fetch(FetchDescriptor<UserBodyProfile>()).map(\.nutritionFilterFields)
    }

    private func backup(of context: ModelContext) throws -> Data {
        try context.save()
        return try DataExportService.makeExport(context: context).data
    }

    func testReplaceRestoreBringsBackMealPlans() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        // Zielskalierte Portion mit vielen Nachkommastellen.
        let portion = 2000.0 / 1456.0
        let plan = addPlan(to: context, recipeIDs: ["r1", "r2"], portion: portion)
        plan.isManuallyAdjusted = true
        plan.generatorWarning = "zu wenig Protein"
        let data = try backup(of: context)

        let result = try await DataImportService.performImport(zipData: data, context: context, strategy: .replace)

        XCTAssertEqual(result.errorRows, 0)
        XCTAssertEqual(result.imported["daily_meal_plans.csv"], 1)
        XCTAssertEqual(result.imported["planned_meal_assignments.csv"], 2)
        let plans = try context.fetch(FetchDescriptor<DailyMealPlan>())
        XCTAssertEqual(plans.map(\.date), [day])
        XCTAssertEqual(plans.first?.isManuallyAdjusted, true)
        XCTAssertEqual(plans.first?.generatorWarning, "zu wenig Protein")
        XCTAssertEqual(plans.first?.assignments.map(\.portionMultiplier), [portion, portion])
        XCTAssertEqual(plans.first?.assignments.allSatisfy { $0.mealType == .lunch }, true)
        XCTAssertEqual(try meals(in: context), ["r1", "r2"])
    }

    /// Die App findet einen Plan über genau seinen Zeitpunkt - auch ein in einer anderen
    /// Zeitzone angelegter darf beim Zurückspielen nicht verschoben werden.
    func testRestoreKeepsTheInstantOfAPlanFromAnotherTimeZone() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let stored = day.addingTimeInterval(-5 * 3600)
        addPlan(to: context, recipeIDs: ["r1"]).date = stored
        let data = try backup(of: context)

        _ = try await DataImportService.performImport(zipData: data, context: context, strategy: .replace)

        XCTAssertEqual(try context.fetch(FetchDescriptor<DailyMealPlan>()).map(\.date), [stored])
    }

    func testImportingTwiceDoesNotDuplicateMeals() async throws {
        let source = try makeContainer()
        addPlan(to: source.mainContext, recipeIDs: ["r1"])
        let data = try backup(of: source.mainContext)
        let target = try makeContainer()

        _ = try await DataImportService.performImport(zipData: data, context: target.mainContext)
        let second = try await DataImportService.performImport(zipData: data, context: target.mainContext)

        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<DailyMealPlan>()), 1)
        XCTAssertEqual(try meals(in: target.mainContext), ["r1"])
        XCTAssertEqual(second.skipped["daily_meal_plans.csv"], 1)
        XCTAssertEqual(second.skipped["planned_meal_assignments.csv"], 1)
    }

    func testAppendKeepsADayThatAlreadyHasMeals() async throws {
        let source = try makeContainer()
        addPlan(to: source.mainContext, recipeIDs: ["backup"])
        let data = try backup(of: source.mainContext)
        let target = try makeContainer()
        addPlan(to: target.mainContext, recipeIDs: ["local"])
        try target.mainContext.save()

        _ = try await DataImportService.performImport(zipData: data, context: target.mainContext)

        XCTAssertEqual(try meals(in: target.mainContext), ["local"])
    }

    /// Review DA-07: derselbe Tag, in einer anderen Zeitzone angelegt.
    func testAppendKeepsADayThatWasPlannedInAnotherTimeZone() async throws {
        let source = try makeContainer()
        addPlan(to: source.mainContext, recipeIDs: ["backup"]).date = day.addingTimeInterval(-3600)
        let data = try backup(of: source.mainContext)
        let target = try makeContainer()
        addPlan(to: target.mainContext, recipeIDs: ["local"])
        try target.mainContext.save()

        _ = try await DataImportService.performImport(zipData: data, context: target.mainContext)

        XCTAssertEqual(try meals(in: target.mainContext), ["local"])
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<DailyMealPlan>()), 1)
    }

    func testAppendFillsAnEmptyPlanOfTheSameDay() async throws {
        let source = try makeContainer()
        addPlan(to: source.mainContext, recipeIDs: ["backup"])
        let data = try backup(of: source.mainContext)
        let target = try makeContainer()
        addPlan(to: target.mainContext, recipeIDs: [])
        try target.mainContext.save()

        _ = try await DataImportService.performImport(zipData: data, context: target.mainContext)

        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<DailyMealPlan>()), 1)
        XCTAssertEqual(try meals(in: target.mainContext), ["backup"])
    }

    func testReplaceRestoreBringsBackNutritionFilters() async throws {
        let source = try makeContainer()
        addProfile(to: source.mainContext).nutritionFilterFields = filters
        let data = try backup(of: source.mainContext)
        let target = try makeContainer()
        addProfile(to: target.mainContext)
        try target.mainContext.save()

        _ = try await DataImportService.performImport(zipData: data, context: target.mainContext, strategy: .replace)

        XCTAssertEqual(try filterFields(in: target.mainContext), [filters])
    }

    func testReplaceFromAnOlderBackupKeepsTheCurrentNutritionFilters() async throws {
        let target = try makeContainer()
        addProfile(to: target.mainContext).nutritionFilterFields = filters
        try target.mainContext.save()

        _ = try await DataImportService.performImport(
            zipData: try olderBackup(), context: target.mainContext, strategy: .replace)

        XCTAssertEqual(try filterFields(in: target.mainContext), [filters])
    }

    /// Eine Sicherung ohne die Filter-Spalten, von Hand gebaut.
    private func olderBackup() throws -> Data {
        let files = [
            ("meta.json", #"{"formatVersion":"1.0.0","exportedAt":"2026-11-28T00:00:00Z","appVersion":"1.0"}"#),
            ("profile.csv", "id,birth_date,height_cm,profile,environment\r\nP,1990-01-01T00:00:00.000Z,172,male,gym\r\n")
        ]
        let archive = try Archive(accessMode: .create)
        for (name, text) in files {
            let data = Data(text.utf8)
            try archive.addEntry(
                with: name, type: .file,
                uncompressedSize: Int64(data.count), compressionMethod: .deflate,
                provider: { position, size in data.subdata(in: Int(position)..<min(Int(position) + size, data.count)) }
            )
        }
        return try XCTUnwrap(archive.data)
    }
}
#endif
