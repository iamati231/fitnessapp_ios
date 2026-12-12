import XCTest
import Foundation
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

    // MARK: - Decodier-Test: altes JSON ohne trainingFocus -> nil

    func testInputDecodesWithoutTrainingFocusKey() throws {
        // JSON representation of a PlanGeneratorInput that was persisted BEFORE Phase B
        // (no "trainingFocus" key). Must decode without error and produce nil.
        let json = """
        {"selections":[],"equipmentPreferences":[],"usesFixedWeekdays":false,"fixedWeekdays":[]}
        """.data(using: .utf8)!
        let input = try JSONDecoder().decode(PlanGeneratorInput.self, from: json)
        XCTAssertNil(input.trainingFocus, "fehlender Key muss nil ergeben, nicht .balanced")
    }

    // MARK: - Matrix-Test: generate(nil)==generate(.balanced)==generate(.lowerBody)==generate(.upperBody)

    /// Phase B-Invariante: PlanGenerator.generate liefert identischen Planinhalt fuer alle vier Fokus-Werte.
    /// In Phase C wird nur der .lowerBody/.upperBody-Zweig entfernt;
    /// der nil==.balanced-Teil bleibt dauerhaft.
    func testGenerateProducesSameDaysRegardlessOfFocusAcrossMatrix() {
        // Zellen: 3 Kinds × Tage 1–7 × 2 Tracks = 42 Kombinationen
        let kinds: [TrainingTypeKind] = [.barbell, .dumbbell, .bodyweight]
        let tracks: [ExperienceTrack] = [.starter, .experienced]
        let allFocus: [TrainingFocus] = [.balanced, .lowerBody, .upperBody]
        var failures: [String] = []

        for kind in kinds {
            for days in 1...7 {
                for track in tracks {
                    let selections = [PlanGeneratorTypeSelection(
                        kind: kind, daysPerWeek: days, sessionDurationMinutes: 45,
                        experience: track == .starter ? .beginner : .intermediate
                    )]
                    let equipment: Set<Equipment> = kind == .barbell ? [.barbell] : (kind == .dumbbell ? [.dumbbell] : [])

                    // nil entspricht .balanced (kein Fokus gesetzt)
                    let refResult = PlanGenerator.generate(from: PlanGeneratorInput(
                        selections: selections, equipmentPreferences: equipment,
                        usesFixedWeekdays: false, experienceTrack: track, trainingFocus: nil
                    ), shuffle: false)
                    let refDays = refResult.days.map(\.spec)

                    for focus in allFocus {
                        let testResult = PlanGenerator.generate(from: PlanGeneratorInput(
                            selections: selections, equipmentPreferences: equipment,
                            usesFixedWeekdays: false, experienceTrack: track, trainingFocus: focus
                        ), shuffle: false)
                        if refDays != testResult.days.map(\.spec) {
                            failures.append("\(kind.rawValue)/\(days)d/\(track.rawValue)/focus=\(focus.rawValue)")
                        }
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty,
            "Phase-B-Invariante verletzt (generate sollte identisch sein): \(failures.joined(separator: ", "))")
    }

    // MARK: - Helpers

    private func makeRequest(focus: TrainingFocus = .balanced) -> OnboardingPlanRequest {
        OnboardingPlanRequest(
            goal: .hybrid, track: nil, days: 3, environment: .gym,
            equipmentContext: EquipmentPlanningContext(
                effectiveProfile: UserEquipmentProfile(), source: .unconfirmed
            ),
            confirmedLegacyEquipment: [], enduranceModality: nil,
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
