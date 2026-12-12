import XCTest
@testable import DeltiqCore

/// Issue #312 (Phase 5), Audit A4/B5: die Kernlogik hinter "Neu rechnen frischt Baseline/Track auf" und der
/// Wochentags-Vollstaendigkeit im Builder. Die SwiftData-Seite pinnt `GeneratedPlanRecalcRegressionTests`.
final class PlanInputAuditFixesTests: XCTestCase {

    private func input(bands: BaselineBands? = nil, track: ExperienceTrack? = nil) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [.barbell], usesFixedWeekdays: true, fixedWeekdays: [2, 4, 6],
            trainingGoal: .strength, baselineBands: bands, experienceTrack: track
        )
    }

    func testRefreshingOverridesOnlyWhatIsGivenAndNeverClearsAStoredValue() {
        let high = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .unknown)
        let stored = input(bands: .conservative, track: .experienced)

        XCTAssertEqual(stored.refreshing(baselineBands: nil, experienceTrack: nil), stored, "nil = keine neue Aussage")
        let refreshed = stored.refreshing(baselineBands: high, experienceTrack: .returner)
        XCTAssertEqual(refreshed.baselineBands, high)
        XCTAssertEqual(refreshed.experienceTrack, .returner)
        XCTAssertEqual(stored.refreshing(baselineBands: high, experienceTrack: nil).experienceTrack, .experienced)
    }

    func testRefreshingKeepsEverythingElseOfTheInput() {
        let high = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .unknown)
        let stored = input()
        let refreshed = stored.refreshing(baselineBands: high, experienceTrack: .starter)
        XCTAssertEqual(refreshed.selections, stored.selections)
        XCTAssertEqual(refreshed.fixedWeekdays, stored.fixedWeekdays)
        XCTAssertEqual(refreshed.trainingGoal, stored.trainingGoal)
        XCTAssertEqual(refreshed.equipmentPreferences, stored.equipmentPreferences)
    }

    func testAnUntestedUserKeepsTheStoredConservativeBandsOnRecalculation() {
        // Kein gespeicherter Start-Check im Profil -> der Aufrufer uebergibt nil.
        let stored = input(bands: .conservative)
        XCTAssertEqual(stored.refreshing(baselineBands: nil, experienceTrack: nil).baselineBands, .conservative)
    }

    func testFixedWeekdaysNeedExactlyAsManyDaysAsThePlanHas() {
        typealias Choice = (usesFixed: Bool, chosen: Int, days: Int, complete: Bool)
        let table: [Choice] = [
            (false, 0, 4, true),   // "Nur Reihenfolge": keine Tage noetig
            (false, 2, 4, true),   // unbenutzte Reste einer frueheren Auswahl stoeren nicht
            (true, 4, 4, true),
            (true, 2, 4, false),   // zu wenige: Auswahl wuerde still durch Standardtage ersetzt
            (true, 5, 4, false),   // zu viele (Tage nachtraeglich reduziert)
            (true, 0, 3, false),
        ]
        for row in table {
            XCTAssertEqual(
                PlanGeneratorInput.hasCompleteWeekdayChoice(usesFixedWeekdays: row.usesFixed, chosenCount: row.chosen, dayCount: row.days),
                row.complete, "\(row)"
            )
        }
    }

    /// Audit A3 setzt voraus: ein UNVERAENDERTER Entwurf bildet die Generator-Ausgabe verlustfrei ab. Sonst
    /// gaelten unveraenderte Wizard-Tage beim Uebernehmen als "editiert" und "Neu rechnen" liesse sie liegen.
    func testAnUneditedDraftReproducesTheGeneratorOutputForEveryTrainingTypeAndDayCount() {
        var inputs: [(String, PlanGeneratorInput)] = []
        for kind in TrainingTypeKind.allCases {
            for days in 1...4 {
                inputs.append(("\(kind) x\(days)", PlanGeneratorInput(
                    selections: [PlanGeneratorTypeSelection(kind: kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: .intermediate)],
                    equipmentPreferences: [], usesFixedWeekdays: false
                )))
            }
        }
        inputs.append(("mixed", PlanGeneratorInput(
            selections: [
                PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 2, sessionDurationMinutes: 60, experience: .intermediate),
                PlanGeneratorTypeSelection(kind: .running, daysPerWeek: 2, sessionDurationMinutes: 40, experience: .beginner),
            ],
            equipmentPreferences: [], usesFixedWeekdays: false
        )))
        for (label, input) in inputs {
            let specs = PlanGenerator.generate(from: input).days.map(\.spec).sorted { $0.sequenceIndex < $1.sequenceIndex }
            XCTAssertEqual(PlanDraft(generated: specs).resolvedDaySpecs, specs, label)
        }
    }
}
