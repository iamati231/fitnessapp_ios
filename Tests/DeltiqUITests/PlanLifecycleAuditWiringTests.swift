#if canImport(SwiftUI) && canImport(UIKit)
import XCTest

/// Issue #312 (Phase 5), Audit A4/A8/B5 - die Logik steht in Core/Data (`PlanInputAuditFixesTests`,
/// `GeneratedPlanRecalcRegressionTests`); diese Tests pinnen nur die Verdrahtung in Builder und Editor.
final class PlanLifecycleAuditWiringTests: XCTestCase {

    func testBuilderBlocksNextUntilTheFixedWeekdayChoiceIsComplete() throws {
        let source = try UISourceScan.contents(of: "Workout/PlanBuilderView.swift")
        let helper = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private var hasCompleteWeekdayChoice: Bool {", in: source))
        XCTAssertTrue(helper.contains("PlanGeneratorInput.hasCompleteWeekdayChoice("))
        XCTAssertTrue(helper.contains("dayCount: totalSelectedDays"), "B5: gegen die Tageszahl, die das Raster verlangt")
        XCTAssertTrue(source.contains("|| (step == .equipment && !hasCompleteWeekdayChoice)"),
                      "B5: nur das \"Weiter\" des Schritts mit dem Wochentags-Raster haengt an der Pruefung - nicht der Typen-Schritt")
        XCTAssertFalse(source.contains("step == .types && ((isPreSeededFlow ? selectedKinds.isEmpty : !canAdvanceFromGoalStep) || !hasCompleteWeekdayChoice)"))
    }

    func testEditorRecalculationPassesTheCurrentBaselineAndTrackAndKeepsTheMenuForUnreadableInput() throws {
        let source = try UISourceScan.contents(of: "Workout/PlanEditorView.swift")
        let recalc = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func recalculateFromGenerator() {", in: source))
        XCTAssertTrue(recalc.contains("baselineBands: userProfiles.first?.baselineAssessment"), "A4")
        XCTAssertTrue(recalc.contains("experienceTrack: userProfiles.first?.experienceTrack"), "A4")
        XCTAssertTrue(source.contains("let showsRecalculate = plan.generatorInputRaw != nil"), "A8: Menuepunkt bleibt auch bei unlesbarer Vorgabe")
    }
}
#endif
