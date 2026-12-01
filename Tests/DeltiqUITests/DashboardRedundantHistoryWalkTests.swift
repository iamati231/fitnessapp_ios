import XCTest

/// Folge-Fund zu `DashboardLazyWidgetRenderingTests`: die LazyVStack allein hat
/// die 0x8BADF00D-Watchdog-Crashes nicht verhindert, weil die betroffenen
/// Karten weit oben stehen und beim App-Start trotzdem sofort berechnet
/// werden. Zwei konkrete Redundanzen in der kompletten Trainingshistorie:
///   - `hadVolumeRecordWeek` und `volumeByWeek` liefen denselben
///     `completedSessions`-Flatmap zweimal.
///   - `compoundSeries` lief denselben Flatmap ueber ALLE Sessions 5x (einmal
///     pro Eintrag in `compoundLiftNames`), statt einmal zu gruppieren.
/// Liest den Produktionscode direkt von Disk (wie DashboardLazyWidgetRenderingTests).
final class DashboardRedundantHistoryWalkTests: XCTestCase {

    private var source: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // DeltiqUITests
                .deletingLastPathComponent() // Tests
                .deletingLastPathComponent() // repo root
                .appendingPathComponent("Sources/DeltiqUI/DashboardView.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testVolumeLogsProjectionIsSharedNotDuplicated() throws {
        let contents = try source

        XCTAssertTrue(
            contents.contains("private var realWorkoutVolumeLogs:"),
            "hadVolumeRecordWeek and volumeByWeek must share one logs projection instead of "
                + "each re-walking the full session history."
        )
        XCTAssertEqual(
            contents.components(separatedBy: ".flatMap(\\.workingSetLogs)\n            .map { log -> (date: Date, weightKg: Double").count - 1,
            1,
            "The real-workout volume-log projection must appear exactly once (shared), not once "
                + "per caller."
        )
    }

    func testCompoundSeriesGroupsOncePerName() throws {
        let contents = try source

        XCTAssertTrue(
            contents.contains("let logsByName = Dictionary(grouping: completedSessions.flatMap(\\.workingSetLogs)"),
            "compoundSeries must group the full set-log history once, not re-flatMap "
                + "completedSessions for every entry in compoundLiftNames."
        )
        XCTAssertFalse(
            contents.contains("""
            let liftLogs = completedSessions.flatMap { session in
                session.workingSetLogs.filter { log in
            """),
            "Must not regress back to the per-lift-name full-history flatMap inside compoundSeries."
        )
    }
}
