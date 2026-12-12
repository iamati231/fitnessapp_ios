import XCTest
@testable import DeltiqCore

/// Phase D Task 16: DosingExplanation liefert Schwerpunkt-Schlussel.
final class DosingExplanationFocusTests: XCTestCase {

    // MARK: - Hilfsfunktion

    private func makeInput(focus: TrainingFocus?) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 60, experience: .intermediate
            )],
            equipmentPreferences: [.barbell, .dumbbell],
            usesFixedWeekdays: false,
            experienceTrack: .experienced,
            trainingFocus: focus
        )
    }

    // MARK: - allKeys enthaelt die 3 neuen Schlussel

    func testAllKeysContainFocusKeys() {
        let keys = DosingExplanation.allKeys
        XCTAssertTrue(keys.contains(DosingExplanation.focusLowerBodyKey))
        XCTAssertTrue(keys.contains(DosingExplanation.focusUpperBodyKey))
        XCTAssertTrue(keys.contains(DosingExplanation.focusUnavailableKey))
    }

    // MARK: - Generator-Pfad

    func testGeneratorLowerBodyAppendsFocusKey() {
        let keys = DosingExplanation.keys(for: makeInput(focus: .lowerBody))
        XCTAssertTrue(keys.contains(DosingExplanation.focusLowerBodyKey),
                      "Generator lowerBody muss focusLowerBodyKey liefern")
    }

    func testGeneratorUpperBodyAppendsFocusKey() {
        let keys = DosingExplanation.keys(for: makeInput(focus: .upperBody))
        XCTAssertTrue(keys.contains(DosingExplanation.focusUpperBodyKey),
                      "Generator upperBody muss focusUpperBodyKey liefern")
    }

    func testGeneratorBalancedHasNoFocusKey() {
        let keys = DosingExplanation.keys(for: makeInput(focus: .balanced))
        XCTAssertFalse(keys.contains(DosingExplanation.focusLowerBodyKey))
        XCTAssertFalse(keys.contains(DosingExplanation.focusUpperBodyKey))
        XCTAssertFalse(keys.contains(DosingExplanation.focusUnavailableKey))
    }

    func testGeneratorNilFocusHasNoFocusKey() {
        let keys = DosingExplanation.keys(for: makeInput(focus: nil))
        XCTAssertFalse(keys.contains(DosingExplanation.focusLowerBodyKey))
        XCTAssertFalse(keys.contains(DosingExplanation.focusUpperBodyKey))
        XCTAssertFalse(keys.contains(DosingExplanation.focusUnavailableKey))
    }

    // MARK: - Template-Pfad: applied

    func testTemplateAppliedLowerBodyAppendsFocusKey() {
        guard let template = ProgramTemplates.all.first(where: { $0.id == "full_body" }) else {
            return XCTFail("full_body nicht gefunden")
        }
        let profile = UserEquipmentProfile()
        let context = SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)
        let selection = PlanSelectionResolver.resolve(
            template: template, profile: profile, context: context, focus: .lowerBody)
        guard case .applied = selection.focusOutcome else { return }
        let keys = DosingExplanation.keys(for: template, experienceTrack: nil, selection: selection)
        XCTAssertTrue(keys.contains(DosingExplanation.focusLowerBodyKey),
                      "Template applied(lowerBody) muss focusLowerBodyKey liefern")
    }

    func testTemplateExemptNonBalancedAppendsUnavailableKey() {
        guard let template = ProgramTemplates.all.first(where: { $0.id == "powerlifting_5x5" }) else {
            return XCTFail("powerlifting_5x5 nicht gefunden")
        }
        let profile = UserEquipmentProfile()
        let context = SubstitutionContext(goal: .strength, experienceTrack: nil)
        let selection = PlanSelectionResolver.resolve(
            template: template, profile: profile, context: context, focus: .lowerBody)
        guard case .exempt = selection.focusOutcome else {
            return XCTFail("powerlifting_5x5 lowerBody sollte exempt sein")
        }
        let keys = DosingExplanation.keys(for: template, experienceTrack: nil, selection: selection)
        XCTAssertTrue(keys.contains(DosingExplanation.focusUnavailableKey),
                      "Template exempt + nicht-balanced muss focusUnavailableKey liefern")
    }

    func testTemplateNotRequestedHasNoFocusKey() {
        guard let template = ProgramTemplates.all.first(where: { $0.id == "full_body" }) else {
            return XCTFail("full_body nicht gefunden")
        }
        let profile = UserEquipmentProfile()
        let context = SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)
        let selection = PlanSelectionResolver.resolve(
            template: template, profile: profile, context: context, focus: .balanced)
        let keys = DosingExplanation.keys(for: template, experienceTrack: nil, selection: selection)
        XCTAssertFalse(keys.contains(DosingExplanation.focusLowerBodyKey))
        XCTAssertFalse(keys.contains(DosingExplanation.focusUpperBodyKey))
        XCTAssertFalse(keys.contains(DosingExplanation.focusUnavailableKey))
    }
}
