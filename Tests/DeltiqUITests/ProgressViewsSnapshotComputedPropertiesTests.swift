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

    // MARK: - StrengthExerciseDetailView (navigationDestination pushed on exercise-row tap)

    /// Follow-up Crash-Fund: "klicke ich auf einen Datensatz haengt die App" -
    /// the two detail destinations (pushed via navigationDestination(item:),
    /// whose closure is re-evaluated repeatedly while pushed) had the exact
    /// same redundant-recompute bug as their parent list screens, just never
    /// fixed. A long-standing "Crash-Fix: .automatic(desiredCount:)" comment
    /// in this file already documented the same 0x8BADF00D watchdog stack -
    /// that fix solved the axis-label symptom but not the underlying cost.
    func testStrengthExerciseDetailViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("private func oneRMSection(_ points:"),
                      "oneRMSection must take a snapshotted `points` parameter, not read the "
                          + "computed `points` property 2-3x per render (isEmpty check, axis ticks, "
                          + "the Chart's own ForEach).")
        XCTAssertTrue(contents.contains("private func bestSetsSection(_ bestSets:"),
                      "bestSetsSection must take a snapshotted `bestSets` parameter.")
        XCTAssertFalse(contents.contains("private var chartXAxisTickDates"),
                       "chartXAxisTickDates must not be a standalone computed property - it adds "
                           + "another redundant read of `points` on top of the ones above.")
    }

    // MARK: - MuscleGroupDetailView (navigationDestination pushed on muscle-row tap)

    func testMuscleGroupDetailViewHasNoRedundantComputedProperties() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        XCTAssertFalse(contents.contains("private var totalSets"),
                       "totalSets must not be a standalone computed property - it re-reads "
                           + "weeklyPoints independently of the other call sites below.")
        XCTAssertFalse(contents.contains("private var currentBucket"),
                       "currentBucket must not be a standalone computed property read separately "
                           + "by both bucketLabel and bucketColor.")
        XCTAssertFalse(contents.contains("private var chartXAxisTickDates"),
                       "chartXAxisTickDates must not be a standalone computed property - it adds "
                           + "another redundant read of weeklyPoints on top of the ones above.")
    }

    func testMuscleGroupDetailViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        XCTAssertTrue(contents.contains("private func statsRow(total:"))
        XCTAssertTrue(contents.contains("private func chartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func bucketColor(for bucket:"))
    }

    // MARK: - Hang-Fix: off-main-thread recompute (crash reproduced again after the snapshot fix above)

    /// Watchdog-Crash-Fund (2026-12-01): der Snapshot-Fix oben (ein `let`-
    /// Zugriff pro Body-Aufruf statt vier/zwei-bis-drei) hat den Crash NICHT
    /// behoben - "klicke ich auf Brust, die App stuerzt ab" reproduzierte
    /// sich erneut auf einem echten Geraet, auf Build 48 (bereits MIT dem
    /// Snapshot-Fix). Jeder Body-/Closure-Re-Evaluate lief weiterhin
    /// synchron auf dem Hauptthread. Fix: die teure Calculator-Berechnung in
    /// `recompute()` auf einen Hintergrund-Task auslagern (`Task.detached`),
    /// das Ergebnis per `@State` zwischenspeichern und nur bei echter
    /// Input-Aenderung neu anstossen (`.task`/`.task(id:)`) - nie mehr als
    /// Teil von `body` selbst.
    func testMuscleGroupDetailViewComputesOffMainThread() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        XCTAssertTrue(contents.contains("Task.detached"),
                      "MuscleGroupDetailView must compute weeklyPointsForMuscle on a background "
                          + "task, not synchronously on the main thread during body - a per-render "
                          + "(or per-closure-re-evaluation) recompute reproduced the 0x8BADF00D "
                          + "watchdog crash on-device even after the snapshot fix above.")
        XCTAssertTrue(contents.contains(".task(id: period)"),
                      "MuscleGroupDetailView must recompute only when `period` actually changes "
                          + "(via .task(id:)), not on every body evaluation.")
        XCTAssertFalse(contents.contains("let points = weeklyPoints"),
                       "body must not synchronously recompute weeklyPoints inline anymore - "
                           + "that's exactly the pattern that still hung the main thread.")
    }

    func testStrengthExerciseDetailViewComputesOffMainThread() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("Task.detached"),
                      "StrengthExerciseDetailView must compute oneRMHistory/bestSets on a "
                          + "background task - same watchdog crash class as MuscleGroupDetailView, "
                          + "confirmed still reproducing on-device after the snapshot fix above.")
        XCTAssertFalse(contents.contains("let onePoints = points"),
                       "body must not synchronously recompute points/bestSets inline anymore.")
    }
}
