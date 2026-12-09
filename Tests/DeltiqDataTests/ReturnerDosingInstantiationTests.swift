#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Issue #318 Punkt 4 (Teil 2): die Wiedereinsteiger-Dosierung muss im GESPEICHERTEN Plan ankommen - bei Vorlagen
/// genau so, wie die Vorschau sie zeigt, und bei Generator-Plaenen genau einmal (der Generator dosiert selbst).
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

    private func totalSets(of plan: TrainingPlan) -> Int {
        plan.days.flatMap(\.activeExercises).reduce(0) { $0 + $1.sets }
    }

    /// Vorschau == gespeicherter Plan: die dosierte Auswahl wird 1:1 instanziiert, und das Volumen liegt unter dem
    /// der unveraenderten Vorlage.
    func testASavedReturnerTemplateHasExactlyThePreviewedPrescriptions() throws {
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.daysPerWeek == 3 && $0.days.contains { $0.timeFormat == nil } })
        func resolved(_ track: ExperienceTrack?) -> ResolvedPlanSelection {
            PlanSelectionResolver.resolve(
                template: template, profile: UserEquipmentProfile(),
                context: SubstitutionContext(goal: .hybrid, experienceTrack: track)
            )
        }
        let undosed = resolved(.returner)
        let dosed = undosed.withReturnerDosing(for: .returner)

        let plan = ProgramInstantiator.instantiate(template, in: context, resolvedSelection: dosed)
        let saved = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
        let previewed = dosed.days.sorted { $0.sequenceIndex < $1.sequenceIndex }
        XCTAssertEqual(saved.count, previewed.count)
        for (day, spec) in zip(saved, previewed) {
            let exercises = day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }
            XCTAssertEqual(exercises.map(\.name), spec.exercises.map(\.name), "\(spec.name): Uebungen")
            for (exercise, exerciseSpec) in zip(exercises, spec.exercises) {
                XCTAssertEqual(exercise.sets, exerciseSpec.sets, "\(spec.name)/\(exercise.name): Saetze")
                XCTAssertEqual(exercise.targetRir, exerciseSpec.targetRir, "\(spec.name)/\(exercise.name): RIR")
                XCTAssertEqual([exercise.repsMin, exercise.repsMax], [exerciseSpec.repsMin, exerciseSpec.repsMax], "\(spec.name)/\(exercise.name): Wdh.")
            }
        }

        let fullPlan = ProgramInstantiator.instantiate(template, in: context, resolvedSelection: undosed)
        XCTAssertLessThan(totalSets(of: plan), totalSets(of: fullPlan), "ein Wiedereinsteiger startet mit weniger Volumen")
    }

    /// Wer kein Wiedereinsteiger ist, bekommt die Vorlage unveraendert gespeichert.
    func testANonReturnerTemplateIsSavedUnchanged() throws {
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.daysPerWeek == 3 && $0.days.contains { $0.timeFormat == nil } })
        let selection = PlanSelectionResolver.resolve(
            template: template, profile: UserEquipmentProfile(),
            context: SubstitutionContext(goal: .hybrid, experienceTrack: .experienced)
        )
        let plan = ProgramInstantiator.instantiate(template, in: context, resolvedSelection: selection.withReturnerDosing(for: .experienced))
        let reference = ProgramInstantiator.instantiate(template, in: context, resolvedSelection: selection)
        XCTAssertEqual(totalSets(of: plan), totalSets(of: reference))
        XCTAssertEqual(plan.days.flatMap(\.activeExercises).map(\.targetRir).sorted(),
                       reference.days.flatMap(\.activeExercises).map(\.targetRir).sorted())
    }

    /// Ein Generator-Plan fuer einen Wiedereinsteiger traegt die Dosierung schon in der Vorschau. Gespeichert wird
    /// sie unveraendert - eine zweite Anwendung (Doppelreduktion) wuerde aus 3 Saetzen einen machen und RIR 4 ergeben.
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
        func doses(_ pairs: [(Int, Float)]) -> Set<String> { Set(pairs.map { "\($0.0)x RIR \($0.1)" }) }
        let previewed = doses(preview.days.flatMap { $0.spec.exercises }.filter { !$0.isCardio }.map { ($0.sets, $0.targetRir) })
        let saved = doses(plan.days.flatMap(\.activeExercises).filter { !$0.isCardio }.map { ($0.sets, $0.targetRir) })

        XCTAssertEqual(saved, previewed, "gespeichert = Vorschau")
        XCTAssertEqual(saved, ["\(ReturnerDosing.sets(3))x RIR \(ReturnerDosing.reserve(2))"],
                       "einmal dosiert: 3 -> 2 Saetze und RIR 2 -> 3 (nicht 1 Satz und RIR 4)")
    }
}
#endif
