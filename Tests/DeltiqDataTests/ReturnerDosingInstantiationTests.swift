#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Issue #318 Punkt 4 (Teil 2): die Wiedereinsteiger-Dosierung muss im GESPEICHERTEN Plan ankommen - bei Vorlagen
/// genau so, wie die Vorschau sie zeigt, und bei Generator-Plaenen genau einmal (der Generator dosiert selbst).
///
/// Wie jeder `DeltiqDataTests`-Test nur lokal kompiliert, nicht ausgefuehrt - das CI (macOS) ist das Orakel.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class ReturnerDosingInstantiationTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDownWithError() throws { container = nil }

    /// Kraft-Tag (Aufwaermen, 4-Satz-Compound mit Ziel-RIR 1, 3-Satz-Standard, 1-Satz-Finisher) + Zirkel-Tag.
    private var template: ProgramTemplate {
        ProgramTemplate(
            id: "test_returner_dosing", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 2,
            days: [
                DaySpec(name: "Strength", type: .fullBody, sequenceIndex: 1, exercises: [
                    ExerciseSpec(name: "Reverse Cable Fly", sets: 2, repsMin: 12, repsMax: 15, restSeconds: 45, targetRir: 3, role: .warmup),
                    ExerciseSpec(name: "Bankdrücken", sets: 4, repsMin: 6, repsMax: 8, restSeconds: 120, targetRir: 1),
                    ExerciseSpec(name: "Bulgarische Kniebeuge (KH)", sets: 3, repsMin: 8, repsMax: 12),
                    ExerciseSpec(name: "Rudern einarmig (KH)", sets: 1, repsMin: 10, repsMax: 12)
                ]),
                DaySpec(
                    name: "Circuit", type: .fullBody, sequenceIndex: 2,
                    exercises: [ExerciseSpec(name: "Plank", sets: 3, repsMin: 30, repsMax: 45)],
                    timeFormat: .circuit, timeCapMinutes: 15, circuitRounds: 4, circuitRestSeconds: 20, circuitMode: .toFailure
                )
            ]
        )
    }

    private func selection(of template: ProgramTemplate) -> ResolvedPlanSelection {
        ResolvedPlanSelection(
            templateID: template.id, variantProfile: nil, days: template.days, equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test",
            equipmentSnapshot: UserEquipmentProfile()
        )
    }

    /// "Name -> Saetze x Wiederholungen RIR" je Uebung eines gespeicherten Tages.
    private func doses(of plan: TrainingPlan, day name: String) throws -> [String: String] {
        let day = try XCTUnwrap(plan.days.first { $0.name == name }, "Tag \(name) fehlt")
        return Dictionary(uniqueKeysWithValues: day.exercises.map {
            ($0.name, "\($0.sets)x \($0.repsMin)-\($0.repsMax) RIR \($0.targetRir)")
        })
    }

    /// Die dosierte Auswahl (= die Vorschau) landet 1:1 im gespeicherten Plan: ein Satz weniger und eine Wiederholung
    /// mehr Reserve auf den Kraft-Uebungen; Aufwaermen und Zeitformat-Tag bleiben, wie die Vorlage sie vorgibt.
    func testASavedReturnerTemplateCarriesExactlyThePreviewedDose() throws {
        let dosed = selection(of: template).withReturnerDosing(for: .returner)
        let plan = ProgramInstantiator.instantiate(template, in: context, resolvedSelection: dosed)

        XCTAssertEqual(try doses(of: plan, day: "Strength"), [
            "Reverse Cable Fly": "2x 12-15 RIR 3.0",
            "Bankdrücken": "3x 6-8 RIR 2.0",
            "Bulgarische Kniebeuge (KH)": "2x 8-12 RIR 3.0",
            "Rudern einarmig (KH)": "1x 10-12 RIR 3.0"
        ])
        XCTAssertEqual(try doses(of: plan, day: "Circuit"), ["Plank": "3x 30-45 RIR 2.0"], "Zeitformat-Tage bleiben exakt")
        XCTAssertEqual(plan.days.first { $0.name == "Circuit" }?.circuitRounds, 4)

        // Vorschau == gespeichert, Uebung fuer Uebung.
        for spec in dosed.days {
            let saved = try doses(of: plan, day: spec.name)
            for exercise in spec.exercises {
                XCTAssertEqual(saved[exercise.name], "\(exercise.sets)x \(exercise.repsMin)-\(exercise.repsMax) RIR \(exercise.targetRir)",
                               "\(spec.name)/\(exercise.name)")
            }
        }
    }

    /// Wer kein Wiedereinsteiger ist, bekommt die Vorlage unveraendert gespeichert.
    func testANonReturnerTemplateIsSavedUnchanged() throws {
        let plan = ProgramInstantiator.instantiate(
            template, in: context, resolvedSelection: selection(of: template).withReturnerDosing(for: .experienced)
        )
        XCTAssertEqual(try doses(of: plan, day: "Strength"), [
            "Reverse Cable Fly": "2x 12-15 RIR 3.0",
            "Bankdrücken": "4x 6-8 RIR 1.0",
            "Bulgarische Kniebeuge (KH)": "3x 8-12 RIR 2.0",
            "Rudern einarmig (KH)": "1x 10-12 RIR 2.0"
        ])
    }

    /// Ein Generator-Plan fuer einen Wiedereinsteiger traegt die Dosierung schon in der Vorschau. Gespeichert wird
    /// sie unveraendert - eine zweite Anwendung (Doppelreduktion) wuerde die Reserve noch einmal um 1 erhoehen.
    func testAGeneratorReturnerPlanIsDosedExactlyOnceWhenSaved() throws {
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 60, experience: .intermediate)],
            equipmentPreferences: [], usesFixedWeekdays: false, trainingGoal: .hypertrophy, experienceTrack: .returner
        )
        let preview = PlanGenerator.generate(from: input)
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: input, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile(),
            result: preview, experienceTrack: .returner
        ))
        func summary(_ pairs: [(sets: Int, rir: Float)]) -> Set<String> { Set(pairs.map { "\($0.sets)x RIR \($0.rir)" }) }
        let previewed = summary(preview.days.flatMap { $0.spec.exercises }.filter { !$0.isCardio }.map { ($0.sets, $0.targetRir) })
        let saved = summary(plan.days.flatMap(\.activeExercises).filter { !$0.isCardio }.map { ($0.sets, $0.targetRir) })

        XCTAssertEqual(saved, previewed, "gespeichert = Vorschau")
        // Basis intermediate/hypertrophy: 3 Saetze, RIR 2 -> einmal dosiert 2 Saetze, RIR 3 (zweimal waere RIR 4).
        XCTAssertEqual(saved, ["\(ReturnerDosing.sets(3))x RIR \(ReturnerDosing.reserve(2))"])
    }
}
#endif
