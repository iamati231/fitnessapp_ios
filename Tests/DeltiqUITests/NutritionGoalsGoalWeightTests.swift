import XCTest

/// Nutzer-Wunsch: Wer ein Zielgewicht hat, bekommt Cut oder Bulk vorgeschlagen.
/// Liest den Produktionscode direkt von Disk.
final class NutritionGoalsGoalWeightTests: XCTestCase {

    private func source() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Sources/DeltiqUI/Nutrition/NutritionGoalsView.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testTheDirectionComesFromAMeasurementNotFromTheGoalItself() throws {
        XCTAssertTrue(try source().contains("currentKg: measurements.first?.weightKg,"))
    }

    func testThePickerIsPreselectedOnlyOnce() throws {
        let contents = try source()
        XCTAssertTrue(contents.contains("if !didPreselectGoalType {"))
        XCTAssertTrue(contents.contains("didPreselectGoalType = true"))
        XCTAssertTrue(contents.contains("if let suggested = suggestedGoalType { tdeeGoalType = suggested }"))
    }

    /// Eingegebene Gewichte stehen im Hinweis wie im Profil. Abgeschnitten
    /// waeren aus getippten 176 lbs (gespeichert: 79,83 kg) 175,99 geworden.
    func testTheHintShowsWeightsLikeTheProfileDoes() throws {
        XCTAssertTrue(try source().contains("\"\\(unit.fromKg(kg).formattedWeightInput()) \\(unit.weightLabel)\""))
    }

    func testTheSuggestionOnlyFillsThePickerAndNeverWritesGoals() throws {
        let contents = try source()
        XCTAssertTrue(contents.contains("nutrition.goals.goalWeight.hint"))
        // Geschrieben wird weiterhin nur ueber den Knopf und `apply`.
        XCTAssertEqual(contents.components(separatedBy: "profile.dailyCalorieGoalKcal = goals.kcal").count - 1, 1)
        XCTAssertEqual(contents.components(separatedBy: "adoptFromTDEE(profile: profile").count - 1, 1)
    }
}
