import XCTest

/// apple-design-Skill-Nachaudit (verbleibende Screens nach dem Progress-Tab-
/// Pass in PR #276/#277): 21 weitere Labels bei 10pt, 1pt unter Apples
/// iOS-Minimum von 11pt (HIG typography.md) - der erste Fix-Pass hatte nur
/// die GETEILTEN Theme.swift-Helfer angehoben; jede Datei mit einer eigenen
/// lokalen `.font(.system(size: 10, ...))`-Deklaration blieb unberuehrt.
/// Liest den Produktionscode direkt von Disk, kein SwiftUI-Import noetig.
final class HIGFollowupAuditFixesTests: XCTestCase {

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private func contents(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// Every file that had a size-10 label found by the follow-up audit,
    /// paired with the exact forbidden substring that must no longer appear.
    private static let fixedSites: [(file: String, forbidden: String)] = [
        ("Sources/DeltiqUI/Calculators/OneRepMaxView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Calculators/PlateCalculatorView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Calculators/TDEEView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Calculators/WaterTrackerView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Components/TrainingCalendarCard.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/DashboardView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Nutrition/NutritionDayView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Nutrition/WeekPlannerView.swift", "size: 10))"),
        ("Sources/DeltiqUI/Workout/CircuitWorkoutPlayerView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Workout/EnduranceIntervalPlayerView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Workout/TimedWorkoutPlayerView.swift", "size: 10, weight: .heavy"),
        ("Sources/DeltiqUI/Workout/TimedWorkoutPlayerView.swift", "size: 10, weight: .semibold"),
        ("Sources/DeltiqUI/Workout/SetRow.swift", "size: 10))"),
        ("Sources/DeltiqUI/Workout/WorkoutSummaryView.swift", "size: 10)).foregroundStyle"),
    ]

    func testNoFollowUpAuditLabelsRemainBelowHIGMinimumTypeSize() throws {
        for site in Self.fixedSites {
            let contents = try contents(site.file)
            XCTAssertFalse(
                contents.contains(site.forbidden),
                "\(site.file): must not contain '\(site.forbidden)' - HIG typography.md requires "
                    + ">=11pt on iOS, this was found at 10pt by the follow-up design audit."
            )
        }
    }

    func testSettingsResetButtonIsLeftAlignedLikeEveryOtherRow() throws {
        let contents = try contents("Sources/DeltiqUI/Settings/SettingsView.swift")
        guard let start = contents.range(of: "private var dangerZoneSection: some View {") else {
            return XCTFail("dangerZoneSection nicht gefunden - hat sich SettingsView.swift strukturell geaendert?")
        }
        guard let end = contents.range(of: "\n    }\n\n    // MARK: Reset", range: start.upperBound..<contents.endIndex) else {
            return XCTFail("Ende von dangerZoneSection nicht gefunden")
        }
        let body = contents[start.upperBound..<end.lowerBound]

        XCTAssertFalse(
            body.contains("Spacer()"),
            "The reset button must not center itself with Spacer() - every other row in Settings "
                + "is left-aligned (DeltiqRow convention), centering this one breaks the screen's "
                + "only visual pattern."
        )
        XCTAssertTrue(
            body.contains("alignment: .leading"),
            "The reset button's label must be explicitly left-aligned."
        )
    }
}
