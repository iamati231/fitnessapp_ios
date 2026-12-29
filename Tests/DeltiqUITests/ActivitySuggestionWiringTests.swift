import XCTest

/// Nutzer-Wunsch: Aktivitätslevel aus Schritten und Trainings vorschlagen.
/// Liest den Produktionscode direkt von Disk.
final class ActivitySuggestionWiringTests: XCTestCase {

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testBothScreensShareTheSavedPickAndShowTheSuggestion() throws {
        for screen in ["Sources/DeltiqUI/Calculators/TDEEView.swift",
                       "Sources/DeltiqUI/Nutrition/NutritionGoalsView.swift"] {
            let contents = try source(screen)
            XCTAssertTrue(contents.contains("@AppStorage(\"activity_level\") private var activityRaw: String = \"\""), screen)
            XCTAssertTrue(contents.contains("ActivityLevel.effective(saved: activityRaw, suggestion: activitySuggestion)"), screen)
            XCTAssertTrue(contents.contains("set: { activityRaw = $0.rawValue }"), screen)
            XCTAssertTrue(contents.contains(".background(ActivitySuggestionLoader(suggestion: $activitySuggestion))"), screen)
            XCTAssertTrue(contents.contains("hintRow(activitySuggestion.localizedHint)"), screen)
        }
    }

    func testTheLoaderReadsRealTrainingsAndNeverAsksForPermission() throws {
        let contents = try source("Sources/DeltiqUI/Calculators/ActivitySuggestionLoader.swift")
        XCTAssertTrue(contents.contains("$0.isCompleted == true && $0.isRestDay == false"))
        XCTAssertTrue(contents.contains("private var healthKit: HealthKitController?"))
        XCTAssertFalse(contents.contains("Authorization"))
    }

    func testDailyStepsLeaveOutTheRunningDay() throws {
        let contents = try source("Sources/DeltiqHealth/HealthKitService.swift")
        XCTAssertTrue(contents.contains("let end = calendar.startOfDay(for: Date())"))
        XCTAssertTrue(contents.contains("enumerateStatistics(from: start, to: end.addingTimeInterval(-1))"))
    }

    func testTheSavedPickTravelsWithABackup() throws {
        let contents = try source("Sources/DeltiqData/Export/SettingsPortability.swift")
        XCTAssertTrue(contents.contains("(\"activity_level\""))
    }

    func testTheHealthPermissionTextNamesTheNewUse() throws {
        XCTAssertTrue(try source("App/Deltiq/Info.plist").contains("suggest your activity level"))
    }
}
