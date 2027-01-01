import XCTest

/// Layout-Befunde aus dem HIG-Review. SwiftUI baut nur in der Apple-CI, deshalb prueft der Test den Quelltext.
final class HIGLayoutTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Repo
        return try String(contentsOf: root.appendingPathComponent("Sources/DeltiqUI/\(path)"), encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    func testHeaderTitlesScaleWithTheSystemTextSize() throws {
        let theme = try source("Theme.swift")
        XCTAssertTrue(theme.contains("@ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 24"))
        XCTAssertTrue(theme.contains("@ScaledMetric(relativeTo: .caption2) private var eyebrowSize: CGFloat = 11"))
        XCTAssertFalse(theme.contains(".frame(height: 52)"), "a fixed header height clips larger text")
    }

    func testHistoryRowsDoNotTruncateDatesAndNames() throws {
        let history = try source("History/WorkoutHistoryView.swift")
        XCTAssertFalse(history.contains(".frame(width: 44, height: 44)"), "44 pt are too narrow for a date like 29. Dez.")
        let title = history.components(separatedBy: "Text(session.displayDayName)").last?.prefix(200) ?? ""
        XCTAssertTrue(title.contains(".lineLimit(2)"), "a workout name may use a second line")
    }

    func testHistoryRowsHideAZeroVolume() throws {
        let history = try source("History/WorkoutHistoryView.swift")
        XCTAssertTrue(history.contains("private var hasVolume: Bool { session.totalVolumeKg > 0 }"))
        XCTAssertEqual(history.components(separatedBy: "if hasVolume {").count - 1, 2, "mixed and strength rows")
    }

    func testASingleRecordIsNotPluralised() throws {
        XCTAssertTrue(try source("History/PRHistoryView.swift").contains("\"trophy.exercise.summary.one\""))
        let catalog = try source("Resources/Localizable.xcstrings")
        XCTAssertTrue(catalog.contains("\"trophy.exercise.summary.one\""))
        XCTAssertTrue(catalog.contains("%1$lld PR • zuletzt %2$@"))
        XCTAssertTrue(catalog.contains("%1$lld PR • last %2$@"))
    }

    func testRecordKindIconsHaveSpokenNames() throws {
        let records = try source("History/PRHistoryView.swift")
        XCTAssertTrue(records.contains(".accessibilityLabel(Text(PRKindStyle.shortLabel(kind)))"))
    }

    func testEveryTabFadesUnderTheHeader() throws {
        XCTAssertTrue(try source("Theme.swift").contains("func deltiqScrollEdgeFade() -> some View"))
        for file in ["DashboardView.swift", "Workout/PlansListView.swift", "Progress/ProgressHomeView.swift",
                     "Settings/SettingsView.swift"] {
            XCTAssertTrue(try source(file).contains(".deltiqScrollEdgeFade()"), file)
        }
        // Die Planliste hat keinen Innenabstand oben; die erste Zeile braucht ihn selbst.
        XCTAssertTrue(try source("Workout/PlansListView.swift")
            .contains("EdgeInsets(top: 12, leading: 16, bottom: 0, trailing: 16)"))
        // Ohne Plaene steht die laufende Trainingskarte oben.
        XCTAssertTrue(try source("Workout/PlansListView.swift")
            .contains("EdgeInsets(top: plans.isEmpty ? 12 : 4, leading: 16, bottom: 4, trailing: 16)"))
    }

    func testScrollToTopIncludesTheTopSpacing() throws {
        // Sonst bleibt nach dem Antippen des Tabs die erste Zeile unter der Ausblendung.
        for (file, id) in [("DashboardView.swift", "dashboard-top"), ("Settings/SettingsView.swift", "settings-top")] {
            let code = try source(file)
            let spacing = try XCTUnwrap(code.range(of: ".padding(.bottom, 100)"), file)
            let anchor = try XCTUnwrap(code.range(of: ".id(\"\(id)\")"), file)
            XCTAssertTrue(spacing.upperBound < anchor.lowerBound, "\(file): anchor sits inside the top spacing")
        }
    }

    func testLargerTextNeverRaisesTheSmallestTitleSize() throws {
        // Mit festem Faktor 0,8 stieg die Untergrenze mit der Systemschrift; lange Titel wurden abgeschnitten.
        XCTAssertTrue(try source("Theme.swift").contains(".minimumScaleFactor(min(0.8, 19.2 / titleSize))"))
    }

    func testModalsCloseWithTheStandardSymbol() throws {
        XCTAssertTrue(try source("Theme.swift").contains("struct DeltiqCloseLabel: View"))
        let sites = ["Baseline/BaselineCheckFlowView.swift": 1, "Components/ExerciseGifSheet.swift": 1,
                     "DashboardView.swift": 1, "OnboardingView.swift": 2, "Settings/ExerciseLibraryEditorSheet.swift": 1]
        for (file, count) in sites {
            let code = try source(file)
            XCTAssertFalse(code.contains("\"common.close\""), "\(file) still writes the word Close")
            XCTAssertEqual(code.components(separatedBy: "DeltiqCloseLabel()").count - 1, count, file)
        }
    }

    func testPortionButtonsHaveAFullTapTarget() throws {
        let planner = try source("Nutrition/MealPlannerView.swift")
        let stepper = planner.components(separatedBy: "private func portionStepper").last?
            .components(separatedBy: "// MARK: - Edit Actions").first ?? ""
        XCTAssertEqual(stepper.components(separatedBy: ".frame(width: 44, height: 44)").count - 1, 2)
    }

    func testSettingsRowsAreNotRepeatedAsHeadings() throws {
        let settings = try source("Settings/SettingsView.swift")
        XCTAssertFalse(settings.contains("DeltiqSection(String(localized: \"settings.group."))
    }

    func testSettingsTitleMatchesItsTab() throws {
        let settings = try source("Settings/SettingsView.swift")
        XCTAssertTrue(settings.contains("title: String(localized: \"tab.more\", bundle: .module)"))
    }
}
