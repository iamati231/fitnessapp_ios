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
                    ExerciseSpec(name: "Bench Press", sets: 4, repsMin: 6, repsMax: 8, restSeconds: 120, targetRir: 1),
                    ExerciseSpec(name: "Dumbbell Bulgarian Split Squat", sets: 3, repsMin: 8, repsMax: 12),
                    ExerciseSpec(name: "Dumbbell One-Arm Row", sets: 1, repsMin: 10, repsMax: 12)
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
            "Bench Press": "3x 6-8 RIR 2.0",
            "Dumbbell Bulgarian Split Squat": "2x 8-12 RIR 3.0",
            "Dumbbell One-Arm Row": "1x 10-12 RIR 3.0"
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
            "Bench Press": "4x 6-8 RIR 1.0",
            "Dumbbell Bulgarian Split Squat": "3x 8-12 RIR 2.0",
            "Dumbbell One-Arm Row": "1x 10-12 RIR 2.0"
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

    // MARK: - #318 Punkt 11: Baseline-Dosierung (sehr niedrig -> einzelne Uebungen vorsichtiger)

    /// Druecken und Core "sehr niedrig", Beine und Ziehen hoch.
    private let veryLowPushAndCore = BaselineBands(push: .veryLow, legs: .high, pull: .high, core: .veryLow, cardio: .unknown)
    private let allHigh = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .unknown)

    /// Speichern: die Vorschau landet 1:1 im Plan - nur die Uebung der "sehr niedrigen" Familie ist dosiert (Bankdruecken),
    /// Beine/Ziehen, das Aufwaermen und der Zeitformat-Tag (Plank im Zirkel, obwohl Core "sehr niedrig") bleiben exakt.
    func testASavedTemplateCarriesExactlyThePreviewedBaselineDose() throws {
        let dosed = selection(of: template).withReturnerDosing(for: .experienced, bands: veryLowPushAndCore)
        let plan = ProgramInstantiator.instantiate(template, in: context, resolvedSelection: dosed)

        XCTAssertEqual(try doses(of: plan, day: "Strength"), [
            "Reverse Cable Fly": "2x 12-15 RIR 3.0",
            "Bench Press": "3x 6-8 RIR 2.0",
            "Dumbbell Bulgarian Split Squat": "3x 8-12 RIR 2.0",
            "Dumbbell One-Arm Row": "1x 10-12 RIR 2.0"
        ])
        XCTAssertEqual(try doses(of: plan, day: "Circuit"), ["Plank": "3x 30-45 RIR 2.0"], "Zeitformat-Tage bleiben exakt")

        for spec in dosed.days {
            let saved = try doses(of: plan, day: spec.name)
            for exercise in spec.exercises {
                XCTAssertEqual(saved[exercise.name], "\(exercise.sets)x \(exercise.repsMin)-\(exercise.repsMax) RIR \(exercise.targetRir)",
                               "\(spec.name)/\(exercise.name)")
            }
        }
    }

    /// Kein Test, "konservativ", niedrig/mittel/hoch/unbekannt: die Vorlage wird unveraendert gespeichert.
    func testASavedTemplateWithoutAVeryLowBandIsSavedUnchanged() throws {
        let bandsToTry: [BaselineBands?] = [nil, BaselineBands.conservative, allHigh]
        for bands in bandsToTry {
            let plan = ProgramInstantiator.instantiate(
                template, in: context, resolvedSelection: selection(of: template).withReturnerDosing(for: .experienced, bands: bands)
            )
            XCTAssertEqual(try doses(of: plan, day: "Strength"), [
                "Reverse Cable Fly": "2x 12-15 RIR 3.0",
                "Bench Press": "4x 6-8 RIR 1.0",
                "Dumbbell Bulgarian Split Squat": "3x 8-12 RIR 2.0",
                "Dumbbell One-Arm Row": "1x 10-12 RIR 2.0"
            ], String(describing: bands))
        }
    }

    private var baselineGeneratorSelection: PlanGeneratorTypeSelection {
        PlanGeneratorTypeSelection(
            kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 60, experience: .intermediate,
            equipmentPool: [.barbell, .dumbbell, .machine, .cable, .bodyweight]
        )
    }

    /// Ein Generator-Plan mit "sehr niedrig" traegt die Dosierung schon in der Vorschau. Gespeichert wird sie unveraendert -
    /// eine zweite Anwendung (Doppelreduktion) wuerde die Reserve der betroffenen Uebungen noch einmal erhoehen.
    func testAGeneratorPlanWithAVeryLowBandIsDosedExactlyOnceWhenSaved() throws {
        let input = PlanGeneratorInput(
            selections: [baselineGeneratorSelection], equipmentPreferences: [], usesFixedWeekdays: false,
            trainingGoal: .hypertrophy, baselineBands: veryLowPushAndCore
        )
        let preview = PlanGenerator.generate(from: input)
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: input, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile(), result: preview
        ))
        func summary(_ pairs: [(sets: Int, rir: Float)]) -> Set<String> { Set(pairs.map { "\($0.sets)x RIR \($0.rir)" }) }
        let specs = preview.days.flatMap { $0.spec.exercises }.filter { !$0.isCardio }
        XCTAssertEqual(summary(plan.days.flatMap(\.activeExercises).filter { !$0.isCardio }.map { ($0.sets, $0.targetRir) }),
                       summary(specs.map { ($0.sets, $0.targetRir) }), "gespeichert = Vorschau")

        let affected = specs.filter { ReturnerDosing.baselineApplies(to: $0, bands: veryLowPushAndCore) }
        let others = specs.filter { !ReturnerDosing.baselineApplies(to: $0, bands: veryLowPushAndCore) }
        let baseRir = try XCTUnwrap(others.first?.targetRir, "Beine/Ziehen bleiben im vollen Volumen")
        XCTAssertFalse(affected.isEmpty, "der Plan enthaelt Uebungen der betroffenen Familien")
        XCTAssertTrue(others.allSatisfy { $0.targetRir == baseRir })
        XCTAssertTrue(affected.allSatisfy { $0.targetRir == ReturnerDosing.reserve(baseRir) }, "genau einmal dosiert")
    }

    /// "Neu rechnen" mit frischem Start-Check: "sehr niedrig" dosiert die betroffenen Uebungen genau einmal, und ein spaeterer
    /// Start-Check ohne "sehr niedrig" nimmt die Dosis wieder weg - nichts bleibt stehen, nichts addiert sich.
    func testRecalculateDosesTheFreshBandOnceAndNeverKeepsAStaleDose() throws {
        let input = PlanGeneratorInput(
            selections: [baselineGeneratorSelection], equipmentPreferences: [], usesFixedWeekdays: false, trainingGoal: .hypertrophy
        )
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: input, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile()
        ))
        func doses() -> [(name: String, rir: Float)] {
            plan.days.filter { $0.type != .rest }.flatMap(\.activeExercises).filter { !$0.isCardio }.map { ($0.name, $0.targetRir) }
        }
        func isAffected(_ name: String) -> Bool {
            ExerciseLibraryData.byName[name].map { veryLowPushAndCore.band(for: $0.primaryMuscle) == .veryLow } ?? false
        }
        let baseRir = try XCTUnwrap(doses().first?.rir)
        XCTAssertTrue(doses().allSatisfy { $0.rir == baseRir }, "ohne Start-Check traegt jede Uebung die Basis")

        try PlanGeneratorInstantiator.recalculate(plan, in: context, baselineBands: veryLowPushAndCore, experienceTrack: .experienced)
        let afterVeryLow = doses()
        XCTAssertTrue(afterVeryLow.contains { isAffected($0.name) }, "der neu gerechnete Plan enthaelt betroffene Uebungen")
        for exercise in afterVeryLow {
            XCTAssertEqual(exercise.rir, isAffected(exercise.name) ? ReturnerDosing.reserve(baseRir) : baseRir, exercise.name)
        }

        try PlanGeneratorInstantiator.recalculate(plan, in: context, baselineBands: allHigh, experienceTrack: .experienced)
        XCTAssertTrue(doses().allSatisfy { $0.rir == baseRir }, "eine alte Dosis bleibt nicht stehen und addiert sich nie")
    }
}
#endif
