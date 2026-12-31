import Foundation

/// Lese-Seite der Essensplan-Sicherung (`daily_meal_plans.csv`, `planned_meal_assignments.csv`).
/// Reine Funktionen, damit Prüfung und Duplikatregeln ohne SwiftData testbar sind.
public enum MealPlanCSV {

    public struct PlanRow: Equatable, Sendable {
        public let exportID: String
        /// Unverändert wie gespeichert: Aus diesem Zeitpunkt liest `PlanDay` den Tag.
        public let date: Date
        public let generatorWarning: String?
        public let isManuallyAdjusted: Bool

        public init(exportID: String, date: Date, generatorWarning: String?, isManuallyAdjusted: Bool) {
            self.exportID = exportID
            self.date = date
            self.generatorWarning = generatorWarning
            self.isManuallyAdjusted = isManuallyAdjusted
        }
    }

    public struct MealRow: Equatable, Sendable {
        public let planExportID: String
        public let recipeID: String
        public let mealType: MealType
        public let portionMultiplier: Double

        public init(planExportID: String, recipeID: String, mealType: MealType, portionMultiplier: Double) {
            self.planExportID = planExportID
            self.recipeID = recipeID
            self.mealType = mealType
            self.portionMultiplier = portionMultiplier
        }
    }

    public struct Issue: Equatable, Sendable {
        public let line: Int
        public let reason: String
    }

    /// `occupied`: Tage (`PlanDay.key`), die schon Mahlzeiten haben. Deren Pläne bleiben unangetastet.
    public static func planRows(
        _ reader: CSVReader, occupied: Set<Int>, timeZone: TimeZone = .current
    ) -> (rows: [PlanRow], skipped: Int, issues: [Issue]) {
        var rows: [PlanRow] = []
        var skipped = 0
        var issues: [Issue] = []

        for row in reader.rows() {
            guard let date = row.date("date_utc") else {
                issues.append(Issue(line: row.lineNumber, reason: "missing or invalid date_utc"))
                continue
            }
            guard !occupied.contains(PlanDay.key(date, timeZone: timeZone)) else {
                skipped += 1
                continue
            }
            rows.append(PlanRow(
                exportID: row["id"],
                date: date,
                generatorWarning: row.optionalString("generator_warning"),
                isManuallyAdjusted: row.bool("is_manually_adjusted") ?? false
            ))
        }
        return (rows, skipped, issues)
    }

    public static func mealRows(_ reader: CSVReader) -> (rows: [MealRow], issues: [Issue]) {
        var rows: [MealRow] = []
        var issues: [Issue] = []

        for row in reader.rows() {
            guard let recipeID = row.optionalString("recipe_id") else {
                issues.append(Issue(line: row.lineNumber, reason: "missing recipe_id"))
                continue
            }
            guard let portion = row.double("portion_multiplier"), portion.isFinite, portion > 0 else {
                issues.append(Issue(line: row.lineNumber, reason: "invalid portion_multiplier"))
                continue
            }
            rows.append(MealRow(
                planExportID: row["plan_id"],
                recipeID: recipeID,
                mealType: MealType(rawValue: row["meal_type"]) ?? .snack,
                portionMultiplier: portion
            ))
        }
        return (rows, issues)
    }
}
