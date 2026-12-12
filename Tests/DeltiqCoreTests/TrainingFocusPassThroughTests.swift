import XCTest
@testable import DeltiqCore

/// Phase B: Schwerpunkt wird durchgereicht ohne Wirkung auf den Planinhalt.
/// Wenn Phase C den Rebalancing-Mechanismus einfuehrt, werden diese Tests entfernt/angepasst.
final class TrainingFocusPassThroughTests: XCTestCase {

    // MARK: - PlanGeneratorInput

    func testInputDefaultFocusIsNil() {
        let input = PlanGeneratorInput(
            selections: [], equipmentPreferences: [], usesFixedWeekdays: false
        )
        XCTAssertNil(input.trainingFocus)
    }

    func testInputStoresFocusWithoutEffect() {
        let withNil = PlanGeneratorInput(
            selections: [], equipmentPreferences: [], usesFixedWeekdays: false
        )
        let withBalanced = PlanGeneratorInput(
            selections: [], equipmentPreferences: [], usesFixedWeekdays: false,
            trainingFocus: .balanced
        )
        let withLower = PlanGeneratorInput(
            selections: [], equipmentPreferences: [], usesFixedWeekdays: false,
            trainingFocus: .lowerBody
        )
        // Alle drei haben identische Ausstattungs-Pr‌äferenzen — nur der Fokus unterscheidet sich.
        // In Phase B hat der Fokus noch keinen Einfluss auf Selections o.ä.
        XCTAssertEqual(withNil.selections.count, withBalanced.selections.count)
        XCTAssertEqual(withNil.selections.count, withLower.selections.count)
        XCTAssertNil(withNil.trainingFocus)
        XCTAssertEqual(withBalanced.trainingFocus, .balanced)
        XCTAssertEqual(withLower.trainingFocus, .lowerBody)
    }

    func testWithEquipmentProfilePreservesFocus() {
        let input = PlanGeneratorInput(
            selections: [], equipmentPreferences: [], usesFixedWeekdays: false,
            trainingFocus: .upperBody
        )
        let profile = UserEquipmentProfile()
        let copied = input.withEquipmentProfile(profile)
        XCTAssertEqual(copied.trainingFocus, .upperBody)
    }

    func testRefreshingPreservesFocus() {
        let input = PlanGeneratorInput(
            selections: [], equipmentPreferences: [], usesFixedWeekdays: false,
            trainingFocus: .lowerBody
        )
        let refreshed = input.refreshing(baselineBands: nil, experienceTrack: nil)
        XCTAssertEqual(refreshed.trainingFocus, .lowerBody)
    }

    // MARK: - OnboardingPlanRequest

    func testRequestDefaultFocusIsBalanced() {
        let request = makeRequest()
        XCTAssertEqual(request.trainingFocus, .balanced)
    }

    func testRequestStoresFocus() {
        let request = makeRequest(focus: .upperBody)
        XCTAssertEqual(request.trainingFocus, .upperBody)
    }

    // MARK: - ResolvedPlanSelection

    func testResolvedSelectionDefaultFocusIsBalanced() {
        let sel = makeResolvedSelection()
        XCTAssertEqual(sel.trainingFocus, .balanced)
    }

    func testResolvedSelectionStoresFocus() {
        let sel = makeResolvedSelection(focus: .lowerBody)
        XCTAssertEqual(sel.trainingFocus, .lowerBody)
    }

    func testWithReturnerDosingPreservesFocus() {
        let sel = makeResolvedSelection(focus: .upperBody)
        let dosed = sel.withReturnerDosing(for: .returner)
        XCTAssertEqual(dosed.trainingFocus, .upperBody)
    }

    // MARK: - Helpers

    private func makeRequest(focus: TrainingFocus = .balanced) -> OnboardingPlanRequest {
        OnboardingPlanRequest(
            goal: .hybrid, track: nil, days: 3,
            environment: .gym,
            equipmentContext: EquipmentPlanningContext(
                individualProfile: UserEquipmentProfile(), assumedGymEquipment: nil
            ),
            confirmedLegacyEquipment: [],
            enduranceModality: nil,
            trainingFocus: focus
        )
    }

    private func makeResolvedSelection(focus: TrainingFocus = .balanced) -> ResolvedPlanSelection {
        ResolvedPlanSelection(
            templateID: "test", variantProfile: nil, days: [],
            equipmentStatus: .available, appliedAdaptation: nil,
            consideredButUnresolvedAdaptations: [],
            ruleSetVersion: "0", equipmentSnapshot: UserEquipmentProfile(),
            trainingFocus: focus
        )
    }
}
