import XCTest
@testable import DeltiqCore

/// Issue #312 (Phase 5), Audit B3/B4: die Entscheidungslogik hinter den Onboarding-Korrekturen. Die
/// Verdrahtung in `OnboardingView` pinnt `OnboardingAuditFixesWiringTests` (Source-Scan).
final class OnboardingAuditFixesTests: XCTestCase {

    private func selection(days: [DaySpec], conflicts: [BaselineConflict] = []) -> ResolvedPlanSelection {
        ResolvedPlanSelection(
            templateID: "synthetic", variantProfile: nil, days: days, equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test",
            equipmentSnapshot: UserEquipmentProfile(), baselineConflicts: conflicts
        )
    }

    // MARK: - B3: kritischer Konflikt sperrt die Uebernahme

    func testOnlyACriticalConflictBlocksAdoption() {
        let days = [DaySpec(name: "Push", type: .push, sequenceIndex: 1, exercises: [])]
        XCTAssertFalse(selection(days: days).hasCriticalConflict)
        XCTAssertFalse(
            selection(days: days, conflicts: [BaselineConflict(dayName: "Push", exerciseName: "Liegestuetze")]).hasCriticalConflict,
            "eine einzelne entfernte Uebung bleibt uebernehmbar")
        XCTAssertTrue(
            selection(days: days, conflicts: [BaselineConflict(dayName: "Push", exerciseName: "x", isCritical: true)]).hasCriticalConflict)
    }

    func testABaselineThatEmptiesADayIsReportedAsBlocking() {
        let blocked = ExerciseSpec(name: "Wide-Grip Pull-Up", sets: 3, repsMin: 5, repsMax: 8, restSeconds: 120)
        let day = DaySpec(name: "Pull", type: .pull, sequenceIndex: 1, exercises: [blocked])
        let veryLow = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .unknown)
        let adjusted = selection(days: [day]).withBaselineSubstitution(bands: veryLow)
        XCTAssertTrue(adjusted.hasCriticalConflict, "ein leerer Trainingstag darf bei direktem \"Fertig\" nicht still uebernommen werden")
    }

    // MARK: - B4: Gym-Editor startet nicht leer

    func testUntouchedGymEditorStartsWithTheUsualStudioEquipment() {
        let seeded = UserEquipmentProfile().seededForGymEditor()
        XCTAssertEqual(seeded, .gymAssumption, "P1 Planwahl: die Vorbelegung ist die Gym-Annahme ohne Kettlebell/Band")
    }

    func testUnchangedDoneInTheGymEditorKeepsAGymCapableProfile() {
        var confirmed = UserEquipmentProfile().seededForGymEditor()
        confirmed.confirmRemainingAsUnavailable()
        let equipment = confirmed.legacyEquipmentPreferences
        XCTAssertTrue(equipment.isSuperset(of: [.barbell, .dumbbell, .cable, .machine]), "\(equipment)")

        // Gegenprobe: ohne Seed machte dasselbe "Fertig" aus dem Gym einen Koerpergewichtsplan.
        var unseeded = UserEquipmentProfile()
        unseeded.confirmRemainingAsUnavailable()
        XCTAssertEqual(unseeded.legacyEquipmentPreferences, [.bodyweight])
    }

    func testAPartialSelectionIsNeverOverwrittenBySeeding() {
        var partial = UserEquipmentProfile()
        partial.availability[.dumbbell] = .available
        XCTAssertEqual(partial.seededForGymEditor(), partial)
    }
}
