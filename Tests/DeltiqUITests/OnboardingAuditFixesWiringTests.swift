#if canImport(SwiftUI) && canImport(UIKit)
import XCTest

/// Issue #312 (Phase 5), Audit B1/B3/B4/B6/B7 - die Entscheidungslogik steht in Core
/// (`OnboardingAuditFixesTests`); diese Tests pinnen nur die Verdrahtung in `OnboardingView`.
final class OnboardingAuditFixesWiringTests: XCTestCase {

    private func body(of marker: String) throws -> String {
        let source = try UISourceScan.contents(of: "OnboardingView.swift")
        return try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: source), "\(marker) nicht gefunden")
    }

    func testGoingBackFromThePlanStepDiscardsEveryPlanSelection() throws {
        XCTAssertTrue(try body(of: "private func goToPreviousStep() {").contains("discardPlanSelection()"))
        let discard = try body(of: "private func discardPlanSelection() {")
        for call in ["clearSelectedTemplate()", "clearCustomPlan()", "resolvedPlanSelection = nil", "selectedWeekdays = []"] {
            XCTAssertTrue(discard.contains(call), "B1: \(call) fehlt")
        }
    }

    func testDirectFinishDoesNotInstantiateAPlanWithAnEmptyDay() throws {
        let finish = try body(of: "private func finishOnboarding() {")
        let guardRange = try XCTUnwrap(finish.range(of: "freshSelection.hasCriticalConflict"), "B3: Konfliktpruefung fehlt")
        let instantiateRange = try XCTUnwrap(finish.range(of: "ProgramInstantiator.instantiate("))
        XCTAssertLessThan(guardRange.lowerBound, instantiateRange.lowerBound, "B3: erst pruefen, dann instanziieren")
    }

    func testGymAdjustButtonSeedsTheEditorAndTheBaselineSheetGetsTheEffectiveEquipment() throws {
        let source = try UISourceScan.contents(of: "OnboardingView.swift")
        XCTAssertTrue(source.contains("equipmentProfile = equipmentProfile.seededForGymEditor()"), "B4")
        let baselineSheet = try XCTUnwrap(source.range(of: "BaselineCheckFlowView("))
        XCTAssertTrue(source[baselineSheet.upperBound...].prefix(700).contains("equipmentPlanningContext.builderEquipmentPreferences"), "B6")
    }

    func testAFailedProfileSaveStillTellsTheUserAboutTheLostPlan() throws {
        let finish = try body(of: "private func finishOnboarding() {")
        let saveRange = try XCTUnwrap(finish.range(of: "try modelContext.save()"))
        let catchRange = try XCTUnwrap(finish.range(of: "profileDidSave = false", range: saveRange.upperBound..<finish.endIndex))
        let afterCatch = finish[catchRange.upperBound...].prefix(600)
        XCTAssertTrue(afterCatch.contains("OnboardingPlanCreationNotice.markFailed()"), "B7")
    }
}
#endif
