import Foundation
import XCTest

/// Review DA-10: Jedes gespeicherte Feld eines Modells steht in der Sicherung
/// oder hier mit Grund. Quelltext-Pruefung, damit sie ohne SwiftData laeuft.
final class BackupFieldCoverageTests: XCTestCase {

    /// Modell, Baufunktion im Export und Name der Zeilenvariable darin.
    private let tables: [(model: String, builder: String, row: String)] = [
        ("UserBodyProfile", "buildProfile", "p"),
        ("BodyMeasurement", "buildMeasurements", "m"),
        ("WaterEntry", "buildWaterLog", "e"),
        ("PeriodicCheckIn", "buildPeriodicCheckIns", "c"),
        ("MealEntry", "buildMeals", "m"),
        ("MealItem", "buildMealItems", "i"),
        ("DailyMealPlan", "buildDailyMealPlans", "p"),
        ("PlannedMealAssignment", "buildPlannedMealAssignments", "a"),
        ("FoodCatalogEntry", "buildCustomFoodCatalog", "e"),
        ("TrainingPlan", "buildPlans", "p"),
        ("TrainingDay", "buildDays", "d"),
        ("Exercise", "buildExercises", "e"),
        ("WorkoutSession", "buildWorkouts", "s"),
        ("ExerciseLog", "buildLogs", "l"),
        ("PersonalRecordEntry", "buildPRs", "p"),
        ("Gear", "buildGear", "g"),
        ("ExerciseTemplate", "buildCustomExercises", "t"),
    ]

    private let notSaved: [String: Set<String>] = [
        // Ueber `NutritionFilterFields.csvHeaders` geschrieben.
        "UserBodyProfile": ["mealPlanDietaryStyleRaw", "mealPlanRequiresHalal",
                            "mealPlanAllergenExclusionsRaw", "mealPlanExcludedRecipeIDsRaw"],
        // `sourceRaw` steht als `source` drin, den Rest tragen nur Katalog-Eintraege.
        "FoodCatalogEntry": ["sourceRaw", "nameKey", "defaultServingGrams", "servingNameKey"],
        // Wird nach dem Restore neu vergeben.
        "Exercise": ["instanceID"],
        // Geraetegebunden.
        "WorkoutSession": ["healthKitExportedAt"],
        // Setzt `LibrarySeeder` aus dem Katalog.
        "ExerciseTemplate": ["enduranceSportKindRaw", "isDeactivated"],
    ]

    func testEveryStoredFieldIsExported() throws {
        let export = try source("Export/DataExportService.swift")
        for table in tables {
            let builder = try block(after: "private static func \(table.builder)(", in: export)
            let properties = try storedProperties(of: table.model)
            XCTAssertGreaterThan(properties.count, 1, "\(table.model): keine Felder gelesen")

            let excluded = notSaved[table.model] ?? []
            XCTAssertEqual(excluded.subtracting(properties.map { $0.name }), [],
                           "\(table.model): Ausnahme ohne Feld")
            for property in properties where !excluded.contains(property.name) {
                // Die Gegenseite einer Beziehung steht in der Tabelle des Kindes.
                if tables.contains(where: { property.type == "[\($0.model)]" }) { continue }
                XCTAssertNotNil(
                    builder.range(of: "\\b\(table.row)\\.\(property.name)\\b", options: .regularExpression),
                    "\(table.model).\(property.name) fehlt in \(table.builder)")
            }
        }
    }

    // MARK: Quelltext

    private func source(_ path: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Testdatei
            .deletingLastPathComponent() // DeltiqDataTests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqData/" + path)
        return try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
    }

    /// Text zwischen der ersten `{` nach `marker` und der passenden `}`.
    private func block(after marker: String, in text: String) throws -> String {
        let start = try XCTUnwrap(text.range(of: marker), marker)
        let open = try XCTUnwrap(text.range(of: "{", range: start.upperBound..<text.endIndex), marker)
        var depth = 1
        var index = open.upperBound
        while index < text.endIndex {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" {
                depth -= 1
                if depth == 0 { return String(text[open.upperBound..<index]) }
            }
            index = text.index(after: index)
        }
        XCTFail("kein Ende fuer \(marker)")
        return ""
    }

    /// Gespeicherte `var`s auf Klassenebene (berechnete haben `{` statt `=`).
    private func storedProperties(of model: String) throws -> [(name: String, type: String)] {
        let body = try block(after: "final class \(model)", in: source("\(model).swift"))
        let declaration = try NSRegularExpression(
            pattern: #"^\s*(?:@\w+(?:\([^)]*\))?\s*)*(?:public |internal )?(?:private\(set\) )?var (\w+)\s*:\s*([^={]+?)\s*(?:=.*)?$"#)
        var depth = 0
        var properties: [(name: String, type: String)] = []
        for line in body.components(separatedBy: "\n") {
            let code = line.components(separatedBy: "//")[0]
            if depth == 0,
               let match = declaration.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)),
               let name = Range(match.range(at: 1), in: code),
               let type = Range(match.range(at: 2), in: code) {
                properties.append((String(code[name]), String(code[type])))
            }
            depth += code.filter { $0 == "{" }.count - code.filter { $0 == "}" }.count
        }
        return properties
    }
}
