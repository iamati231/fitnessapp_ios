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

    /// Review GE1-12: ein bearbeiteter oder kaputter Stand darf "Neu rechnen" nicht abbrechen lassen.
    func testDecodingClampsDayCountAndDurationFromAnEditedBackup() throws {
        func decoded(days: Int, minutes: Int) throws -> PlanGeneratorTypeSelection {
            let json = "{\"kind\":\"barbell\",\"daysPerWeek\":\(days),\"sessionDurationMinutes\":\(minutes),"
                + "\"experience\":\"intermediate\"}"
            return try JSONDecoder().decode(PlanGeneratorTypeSelection.self, from: Data(json.utf8))
        }
        let negative = try decoded(days: -2, minutes: -30)
        XCTAssertEqual(negative.daysPerWeek, 0)
        XCTAssertEqual(negative.sessionDurationMinutes, 0)
        let huge = try decoded(days: 900, minutes: Int.max / 2)
        XCTAssertEqual(huge.daysPerWeek, 7)
        XCTAssertEqual(huge.sessionDurationMinutes, 600)
        XCTAssertEqual(
            try decoded(days: 3, minutes: 45),
            PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)
        )
    }

    func testAnAbsurdRecoveryDayCountStaysWithinAWeek() {
        let result = PlanGenerator.generate(from: PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 2, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, activeRecoveryDays: 5_000
        ))
        XCTAssertEqual(result.days.count, 2 + 7)
    }

    /// Review GE2-08: "Neu rechnen" nach einer Geraeteaenderung behaelt die bewusst gewaehlte Trainingsart.
    func testANewEquipmentProfileKeepsADeliberatelyChosenKind() {
        func profile(_ items: [EquipmentItem]) -> UserEquipmentProfile {
            var profile = UserEquipmentProfile()
            for item in items { profile.availability[item] = .available }
            profile.confirmRemainingAsUnavailable()
            return profile
        }
        func stored(_ kind: TrainingTypeKind, _ old: UserEquipmentProfile?) -> PlanGeneratorInput {
            PlanGeneratorInput(
                selections: [PlanGeneratorTypeSelection(kind: kind, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
                equipmentPreferences: [], usesFixedWeekdays: false, equipmentProfile: old)
        }
        func kind(_ input: PlanGeneratorInput, after new: UserEquipmentProfile) -> TrainingTypeKind? {
            input.withEquipmentProfile(new).selections.first?.kind
        }
        let gym = profile([.barbell, .dumbbell, .flatBench])
        let gymWithBar = profile([.barbell, .dumbbell, .flatBench, .pullUpBar])
        // Koerpergewicht trotz Studio gewaehlt: bleibt, das neue Profil wird uebernommen.
        let chosen = stored(.bodyweight, gym)
        XCTAssertEqual(chosen.withEquipmentProfile(gymWithBar).selections, chosen.selections)
        XCTAssertEqual(chosen.withEquipmentProfile(gymWithBar).equipmentProfile, gymWithBar)
        // Ohne gespeichertes Profil bleibt eine machbare Wahl ebenfalls.
        XCTAssertEqual(kind(stored(.kettlebell, nil), after: profile([.barbell, .kettlebell])), .kettlebell)
        // Folgte der Plan der obersten Art des alten Profils, wirkt eine Erweiterung.
        XCTAssertEqual(kind(stored(.dumbbell, profile([.dumbbell])), after: gym), .barbell)
        // Geht die Art nicht mehr, wird neu abgeleitet.
        XCTAssertEqual(kind(stored(.barbell, gym), after: profile([.dumbbell])), .dumbbell)
        XCTAssertEqual(kind(stored(.kettlebell, nil), after: profile([])), .bodyweight)
    }

    /// Review PL1-05: die festen Wochentage zaehlen erst beim Anlegen - der Builder behaelt dann den Entwurf.
    func testFixedWeekdaysDoNotChangeTheProposedWeek() {
        let fixed = input()
        let flexible = PlanGeneratorInput(
            selections: fixed.selections, equipmentPreferences: fixed.equipmentPreferences,
            usesFixedWeekdays: false, trainingGoal: .strength
        )

        XCTAssertTrue(fixed.generatesSameWeek(as: flexible))
        XCTAssertEqual(PlanGenerator.generate(from: fixed).days.map(\.spec),
                       PlanGenerator.generate(from: flexible).days.map(\.spec))
        XCTAssertFalse(fixed.generatesSameWeek(as: input(bands: .conservative)))
        XCTAssertFalse(fixed.generatesSameWeek(as: input(track: .returner)))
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

    /// `PlanGeneratorInstantiator.build` haelt am gespeicherten Input das Profil fest, gegen das gebaut wurde. Dabei
    /// ging durch einen feldweisen Neuaufbau der Schwerpunkt verloren - "Neu rechnen" rechnete dann ausgewogen.
    func testStampingAnEquipmentProfileKeepsEveryOtherField() {
        // Jedes Feld abweichend vom Default, sonst faellt sein Verlust nicht auf. `.kettlebell` ohne Pool, weil
        // `withEquipmentProfile` genau das bei `gymFull` umschreibt - hier muss die Art des Nutzers stehen bleiben.
        func fullInput(profile: UserEquipmentProfile?) -> PlanGeneratorInput {
            PlanGeneratorInput(
                selections: [PlanGeneratorTypeSelection(kind: .kettlebell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
                equipmentPreferences: [.kettlebell], usesFixedWeekdays: true, fixedWeekdays: [2, 4, 6],
                trainingGoal: .strength, baselineBands: .conservative, equipmentProfile: profile,
                experienceTrack: .returner, firstWeekIntensity: .veryEasy, activeRecoveryDays: 2, trainingFocus: .lowerBody
            )
        }

        let stamped = fullInput(profile: nil).stampingEquipmentProfile(.gymFull)

        XCTAssertEqual(stamped.trainingFocus, .lowerBody)
        XCTAssertEqual(stamped, fullInput(profile: .gymFull))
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
