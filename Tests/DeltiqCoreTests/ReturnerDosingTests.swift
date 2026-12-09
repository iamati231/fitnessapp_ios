import XCTest
@testable import DeltiqCore

/// Issue #318 Punkt 4: Wiedereinsteiger bekommen bei Vorlagen dieselbe Dosierung wie bei Generator-Plaenen
/// (ein Satz weniger, mindestens zwei; eine Wiederholung mehr Reserve, hoechstens 4). Vorher dosierte nur
/// `PlanGenerator.strengthVolume`; `ProgramInstantiator.makeExercise` kannte weder Track noch Ziel.
final class ReturnerDosingTests: XCTestCase {

    // MARK: - Die Regel

    func testTheRuleOnlyEverDeducts() {
        XCTAssertEqual([1, 2, 3, 4, 5].map(ReturnerDosing.sets), [1, 2, 2, 3, 4],
                       "ein Satz weniger, nie unter zwei - eine Ein-Satz-Uebung bleibt eine")
        XCTAssertEqual([0, 1, 2, 3, 3.5, 4, 4.5, 5].map { ReturnerDosing.reserve(Float($0)) }, [1, 2, 3, 4, 4, 4, 4.5, 5],
                       "eine Wiederholung mehr Reserve, bei 4 gedeckelt - ein hoeherer Wert wird nie gesenkt")
    }

    func testOnlyStrengthWorkingSetsAreDosedAndEverythingElseStaysIntact() {
        let strength = ExerciseSpec(name: "Bankdruecken", sets: 4, repsMin: 6, repsMax: 8, restSeconds: 120, targetRir: 1)
        let dosed = ReturnerDosing.apply(to: strength)
        XCTAssertEqual([dosed.sets, dosed.repsMin, dosed.repsMax, dosed.restSeconds], [3, 6, 8, 120])
        XCTAssertEqual(dosed.targetRir, 2)
        XCTAssertEqual(dosed.name, strength.name)

        let warmup = ExerciseSpec(name: "Rudern", sets: 3, repsMin: 10, repsMax: 12, targetRir: 3, role: .warmup)
        let cardio = ExerciseSpec(name: "Laufen", sets: 3, repsMin: 1, repsMax: 1, isCardio: true)
        XCTAssertEqual(ReturnerDosing.apply(to: warmup), warmup, "Aufwaermen ist kein Arbeitssatz")
        XCTAssertEqual(ReturnerDosing.apply(to: cardio), cardio, "Cardio hat keine Saetze/RIR im Sinn der Regel")
    }

    /// Die Einheit haengt an der einzelnen Vorgabe (Phase 4): Burpees als Wiederholungen bleiben Wiederholungen.
    func testTheUnitOfThePrescriptionSurvivesDosing() {
        let reps = ExerciseSpec(name: "Burpees", sets: 4, repsMin: 10, repsMax: 12, isTimeBased: false)
        let seconds = ExerciseSpec(name: "Burpees", sets: 4, repsMin: 30, repsMax: 45, isTimeBased: true)
        XCTAssertEqual(ReturnerDosing.apply(to: reps).explicitIsTimeBased, false)
        XCTAssertEqual(ReturnerDosing.apply(to: seconds).explicitIsTimeBased, true)
        XCTAssertEqual(ReturnerDosing.apply(to: reps).sets, 3)
    }

    // MARK: - Vorlagen: nur fuer Wiedereinsteiger, nur auf Kraft-Tage

    private func selection(for template: ProgramTemplate) -> ResolvedPlanSelection {
        ResolvedPlanSelection(
            templateID: template.id, variantProfile: nil, days: template.days,
            equipmentStatus: .available, appliedAdaptation: nil, consideredButUnresolvedAdaptations: [],
            ruleSetVersion: "test", equipmentSnapshot: UserEquipmentProfile()
        )
    }

    func testOtherTracksGetTheTemplateUnchanged() {
        let tracks: [ExperienceTrack?] = [nil, .starter, .experienced]
        for template in ProgramTemplates.all {
            let original = selection(for: template)
            for track in tracks {
                XCTAssertEqual(original.withReturnerDosing(for: track), original, "\(template.id)/\(String(describing: track))")
            }
        }
    }

    func testReturnersGetOneSetFewerAndOneMoreRepInReserveOnEveryPlainStrengthDay() {
        var dosedExercises = 0, untouchedExercises = 0, changedTemplates = 0
        for template in ProgramTemplates.all {
            let original = selection(for: template)
            let dosed = original.withReturnerDosing(for: .returner)
            XCTAssertEqual(dosed.days.count, original.days.count, template.id)
            var changed = false
            for (before, after) in zip(original.days, dosed.days) {
                XCTAssertEqual(after.exercises.map(\.name), before.exercises.map(\.name), "\(template.id)/\(before.name): Uebungen")
                XCTAssertEqual(after.timeFormat, before.timeFormat)
                for (old, new) in zip(before.exercises, after.exercises) {
                    let label = "\(template.id)/\(before.name)/\(old.name)"
                    XCTAssertEqual([new.repsMin, new.repsMax, new.restSeconds], [old.repsMin, old.repsMax, old.restSeconds], "\(label): Wdh./Pause bleiben")
                    XCTAssertEqual(new.isTimeBased, old.isTimeBased, "\(label): Einheit")
                    if before.hasPlainSets && !old.isCardio && old.role == .workingSet {
                        dosedExercises += 1
                        XCTAssertEqual(new.sets, ReturnerDosing.sets(old.sets), "\(label): Saetze")
                        XCTAssertEqual(new.targetRir, ReturnerDosing.reserve(old.targetRir), "\(label): RIR")
                        XCTAssertLessThanOrEqual(new.sets, old.sets)
                        XCTAssertGreaterThanOrEqual(new.targetRir, old.targetRir)
                        changed = changed || new != old
                    } else {
                        untouchedExercises += 1
                        XCTAssertEqual(new, old, "\(label): Zeitformat-Tage, Cardio und Aufwaermen bleiben exakt")
                    }
                }
            }
            if changed { changedTemplates += 1 }
        }
        XCTAssertGreaterThan(dosedExercises, 200, "der Katalog besteht ueberwiegend aus Kraft-Tagen")
        XCTAssertGreaterThan(changedTemplates, 10)
        print("[ReturnerDosing] Vorlagen: \(changedTemplates)/\(ProgramTemplates.all.count) veraendert, \(dosedExercises) Uebungen dosiert, \(untouchedExercises) unveraendert")
    }

    // MARK: - Paritaet mit dem Generator

    /// Das Abnahmekriterium aus #318: Wiedereinsteiger-Vorlage und Wiedereinsteiger-Generatorplan gleicher Erfahrung
    /// haben dieselbe Satz-/RIR-Reduktion. Gleicher Ausgangspunkt: der NORMALE Generatorplan als Vorlage durch
    /// `withReturnerDosing` geschickt muss dieselbe Dosis ergeben wie der Wiedereinsteiger-Generatorplan.
    func testReturnerTemplateAndReturnerGeneratorPlanReduceIdentically() {
        func input(_ goal: TrainingGoal, _ experience: DifficultyLevel, _ track: ExperienceTrack?) -> PlanGeneratorInput {
            PlanGeneratorInput(
                selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 60, experience: experience)],
                equipmentPreferences: [], usesFixedWeekdays: false, trainingGoal: goal, experienceTrack: track
            )
        }
        /// Hoechste Satzzahl + RIR-Werte eines Plans. Die RIR ist im ganzen Plan einheitlich. Die Satzzahl nicht ganz:
        /// Zusatz-Uebungen der Muskel-Abdeckung bekommen bei knappem Zeitbudget 2 Saetze - die Basis-Uebungen tragen aber
        /// immer die volle Zahl, und die ist das Maximum (das Budget entscheidet nur, WELCHE Uebungen dazukommen).
        func summary(_ days: [DaySpec]) -> String {
            let working = days.flatMap(\.exercises).filter { !$0.isCardio && $0.role == .workingSet }
            XCTAssertEqual(Set(working.map(\.targetRir)).count, 1, "eine einheitliche Reserve je Plan")
            return "max \(working.map(\.sets).max() ?? 0) Saetze, RIR \(Set(working.map(\.targetRir)).sorted())"
        }
        var compared = 0
        for experience in DifficultyLevel.allCases {
            for goal in TrainingGoal.allCases {
                let normal = PlanGenerator.generate(from: input(goal, experience, nil)).days.map(\.spec)
                let generatorReturner = PlanGenerator.generate(from: input(goal, experience, .returner)).days.map(\.spec)
                let template = ResolvedPlanSelection(
                    templateID: "parity", variantProfile: nil, days: normal, equipmentStatus: .available,
                    appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test",
                    equipmentSnapshot: UserEquipmentProfile()
                ).withReturnerDosing(for: .returner)

                XCTAssertEqual(summary(template.days), summary(generatorReturner), "\(experience)/\(goal)")
                XCTAssertNotEqual(summary(template.days), summary(normal), "\(experience)/\(goal): die Dosierung veraendert etwas")
                compared += 1
            }
        }
        XCTAssertEqual(compared, DifficultyLevel.allCases.count * TrainingGoal.allCases.count)
    }

    // MARK: - Verdrahtung (die UI-Tests laufen im GitHub-CI nicht - dieser Quelltext-Scan schon)

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    /// Vorschau, Uebernahme im Picker und Uebernahme im Onboarding wenden die Dosierung auf dieselbe Auswahl an, und zwar
    /// NACH der Baseline-Ersetzung (auf den endgueltigen Uebungen). Der Generator-Pfad bekommt sie nie ein zweites Mal.
    func testEveryTemplateAdoptionPathAppliesTheDosingAfterTheBaselineSubstitution() throws {
        let picker = try Self.source("Sources/DeltiqUI/Workout/ProgramTemplatePickerView.swift")
        let onboarding = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

        XCTAssertEqual(count("withReturnerDosing(for: experienceTrack)", in: picker), 1, "Vorschau")
        XCTAssertEqual(count("withReturnerDosing(for: profiles.first?.experienceTrack)", in: picker), 1, "Picker-Uebernahme")
        XCTAssertEqual(count("withReturnerDosing(for: resolvedExperienceTrack)", in: onboarding), 2,
                       "Onboarding: Empfehlungs-Hinweis (`coverageHint`) und Uebernahme")
        for (name, text) in [("Picker", picker), ("Onboarding", onboarding)] {
            XCTAssertEqual(count(".withBaselineSubstitution(", in: text), count(".withReturnerDosing(", in: text),
                           "\(name): jede Baseline-Ersetzung einer Vorlagen-Auswahl wird von der Dosierung gefolgt")
        }

        let generator = try Self.source("Sources/DeltiqCore/Programs/PlanGenerator.swift")
        XCTAssertTrue(generator.contains("ReturnerDosing.sets(") && generator.contains("ReturnerDosing.reserve("),
                      "der Generator nutzt dieselbe Regel statt einer eigenen Kopie")
        let generatorInstantiator = try Self.source("Sources/DeltiqData/PlanGeneratorInstantiator.swift")
        XCTAssertFalse(generatorInstantiator.contains("withReturnerDosing"),
                       "Generator-Plaene sind schon dosiert - eine zweite Anwendung waere eine Doppelreduktion")
    }
}
