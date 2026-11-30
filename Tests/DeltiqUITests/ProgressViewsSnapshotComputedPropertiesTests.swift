import XCTest

/// Crash-Fund: zwei 0x8BADF00D-Watchdog-Crashes (Hauptthread haengt mitten in
/// einem SwiftUI-Render-Pass fest, wenn der Hintergrund-Uebergang 5s
/// ueberschreitet) kamen beide aus StrengthProgressView/CardioProgressView/
/// MuscleVolumeProgressView. Ursache: `allLogs`/`allSets`/`allActivities` und
/// die darauf aufbauenden `overviewStats`/`weeklyPoints`/`muscleRanking`/
/// `exerciseSummaries` waren simple computed `var`s, die SwiftData-Relationships
/// (`session.logs`/`session.workingSetLogs`) komplett neu durchlaufen - bei
/// JEDEM Zugriff, nicht gecacht. Da jede Section ihre Property mehrfach las
/// (einmal pro Stat-Zelle im LazyVGrid, einmal pro has*-Gate-Check), kostete
/// EIN Render bis zu ~12 volle Re-Walks der kompletten Trainingshistorie.
/// StrengthProgressView.exercisesSection verschaerfte das zusaetzlich: die
/// ForEach-Zeile las `exerciseSummaries.count` noch einmal INNERHALB der
/// eigenen Closure, macht N+2 Re-Walks fuer N Uebungen.
/// Fix: alle drei Screens snapshotten ihre teure Collection jetzt genau
/// einmal pro Render (als lokales `let`) und reichen das Ergebnis als
/// Parameter an ihre Sections durch - statt die computed Property pro Section
/// erneut zu lesen. Liest den Produktionscode direkt von Disk (wie
/// ProgressPeriodPickerContentSpacingTests), kein SwiftUI-Import noetig.
final class ProgressViewsSnapshotComputedPropertiesTests: XCTestCase {

    private func sourceFile(_ relativePath: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent(relativePath)
    }

    private func contents(_ relativePath: String) throws -> String {
        try String(contentsOf: sourceFile(relativePath), encoding: .utf8)
    }

    // MARK: - StrengthProgressView

    func testStrengthProgressViewDoesNotRereadExerciseSummariesCountPerRow() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertFalse(
            contents.contains("exerciseSummaries.count"),
            "exercisesSection must use its local `summaries` parameter's .count, not re-read the "
                + "computed `exerciseSummaries` property inside the ForEach row closure (that "
                + "re-walks every WorkoutSession's logs once per row)."
        )
    }

    func testStrengthProgressViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("private func overviewSection(_ stats:"),
                      "overviewSection must take a snapshotted `stats` parameter, not read the "
                          + "computed `overviewStats` property once per stat cell.")
        XCTAssertTrue(contents.contains("private func exercisesSection(_ summaries:"),
                      "exercisesSection must take a snapshotted `summaries` parameter.")
    }

    // MARK: - CardioProgressView

    func testCardioProgressViewHasNoRedundantComputedProperties() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/CardioProgressView.swift")
        XCTAssertFalse(contents.contains("private var overviewStats"),
                       "overviewStats must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
        XCTAssertFalse(contents.contains("private var weeklyPoints"),
                       "weeklyPoints must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
    }

    func testCardioProgressViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/CardioProgressView.swift")
        XCTAssertTrue(contents.contains("private func overviewSection(_ stats:"))
        XCTAssertTrue(contents.contains("private func distanceChartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func paceChartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func otherCardioOnlyState(_ stats:"))
    }

    // MARK: - MuscleVolumeProgressView

    func testMuscleVolumeProgressViewHasNoRedundantComputedProperties() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertFalse(contents.contains("private var overviewStats"),
                       "overviewStats must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
        XCTAssertFalse(contents.contains("private var weeklyPoints"),
                       "weeklyPoints must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
        XCTAssertFalse(contents.contains("private var muscleRanking"),
                       "muscleRanking must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
    }

    func testMuscleVolumeProgressViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertTrue(contents.contains("private func overviewSection(_ stats:"))
        XCTAssertTrue(contents.contains("private func chartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func muscleListSection(_ ranking:"))
    }
}
