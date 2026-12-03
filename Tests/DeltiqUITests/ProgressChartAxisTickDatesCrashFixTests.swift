#if canImport(SwiftUI) && canImport(UIKit)
import XCTest
@testable import DeltiqUI

/// Crash-Fund (nicht Teil des urspruenglichen Audits, aus 3 vom Nutzer
/// gelieferten .ips-Crashlogs diagnostiziert): Alle 3 Crashes sind
/// Watchdog-Timeouts (0x8BADF00D, SIGKILL — kein Swift-Trap, keine
/// "Application Specific Information"), haengend tief in SwiftUIs
/// Render-Pipeline (AttributeGraph/KeyPath-Metadata-Aufloesung,
/// `_swift_getKeyPath`/`AnyKeyPath.hash(into:)`) beim Navigieren auf
/// `MuscleGroupDetailView`/`StrengthExerciseDetailView` — die einzigen
/// zwei Screens in diesem Modul mit einer zweiten Navigationsebene UND
/// einem eigenen Chart. Begruendete, aber mangels Geraetezugriff (macbox
/// ohne Guthaben) nicht auf dem Geraet verifizierte Hypothese: `.chartXAxis`s
/// `.automatic(desiredCount:)` ersetzt dynamische Tick-Berechnung durch
/// feste, aus den bereits vorliegenden Datenpunkten abgeleitete Werte.
/// Dieser Test deckt nur die reine, testbare Tick-Auswahl-Logik ab — nicht
/// den Crash selbst (dafuer gibt es kein automatisiertes Repro).
final class ProgressChartAxisTickDatesCrashFixTests: XCTestCase {

    private func dates(_ count: Int, stepDays: Int = 7) -> [Date] {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        return (0..<count).map { base.addingTimeInterval(TimeInterval($0 * stepDays * 86_400)) }
    }

    func testMuscleGroupDetailView_returnsInputUnchangedWhenAtOrBelowDesiredCount() {
        for count in 0...4 {
            let input = dates(count)
            XCTAssertEqual(MuscleGroupDetailView.axisTickDates(from: input), input)
        }
    }

    func testMuscleGroupDetailView_thinsLargerInputToASubsetOfRealDates() {
        let input = dates(12)
        let ticks = MuscleGroupDetailView.axisTickDates(from: input)
        XCTAssertFalse(ticks.isEmpty)
        XCTAssertLessThanOrEqual(ticks.count, input.count)
        XCTAssertTrue(Set(ticks).isSubset(of: Set(input)),
                      "Every returned tick must be one of the real data points, never a fabricated date")
    }

    func testMuscleGroupDetailView_neverProducesMoreTicksThanInputPoints() {
        // The exact .fourWeeks regression scenario: 5 weekly points.
        let input = dates(5)
        let ticks = MuscleGroupDetailView.axisTickDates(from: input)
        XCTAssertLessThanOrEqual(ticks.count, input.count)
        XCTAssertTrue(Set(ticks).isSubset(of: Set(input)))
    }

    func testStrengthExerciseDetailView_returnsInputUnchangedWhenAtOrBelowDesiredCount() {
        for count in 0...4 {
            let input = dates(count, stepDays: 30)
            XCTAssertEqual(StrengthExerciseDetailView.axisTickDates(from: input), input)
        }
    }

    func testStrengthExerciseDetailView_thinsLargerInputToASubsetOfRealDates() {
        let input = dates(20, stepDays: 14)
        let ticks = StrengthExerciseDetailView.axisTickDates(from: input)
        XCTAssertFalse(ticks.isEmpty)
        XCTAssertLessThanOrEqual(ticks.count, input.count)
        XCTAssertTrue(Set(ticks).isSubset(of: Set(input)))
    }

    /// Pins that both charts no longer feed `.automatic(desiredCount:)` the
    /// raw dynamic domain directly — the whole point of this fix.
    func testNeitherChartXAxisUsesAutomaticDesiredCountAnymore() throws {
        func source(relativeToThisFile path: String) throws -> String {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent(path),
                encoding: .utf8
            )
        }
        let muscleGroupSource = try source(relativeToThisFile: "Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        let strengthSource = try source(relativeToThisFile: "Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertFalse(muscleGroupSource.contains(".chartXAxis {\n                AxisMarks(values: .automatic(desiredCount: 4))"))
        // Review-Fund (PR #299): this test referenced the pre-rename
        // `chartXAxisTickDates` property name and had been stale since before
        // this PR - both views now pass a body-local `tickDates` snapshot.
        XCTAssertTrue(muscleGroupSource.contains("AxisMarks(values: tickDates)"))
        XCTAssertTrue(strengthSource.contains("AxisMarks(values: tickDates)"))
    }
}
#endif
