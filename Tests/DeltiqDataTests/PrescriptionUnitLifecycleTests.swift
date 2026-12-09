#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Phase 5 (#312, "Einheit je Vorgabe"): Sekunden oder Wiederholungen haengen an der einzelnen Vorgabe
/// (`ExerciseSpec.explicitIsTimeBased`, Phase 4). Hier der Beweis ueber die Wege, die eine gespeicherte
/// Vorgabe wieder anfassen und echte SwiftData-Container brauchen: Speichern eines Entwurfs, Neu rechnen,
/// Anpassungs-Entwurf an geaendertes Equipment und Backup/Wiederherstellung. (Core-Wege - Ersatzregeln,
/// Uebungstausch, Tagesalternativen, Slot-Aufloesung - deckt `PrescriptionUnitConsistencyTests` ab.)
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class PrescriptionUnitLifecycleTests: XCTestCase {

    private var containers: [ModelContainer] = []

    override func tearDownWithError() throws { containers = [] }

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        containers.append(container)
        return container
    }

    private func makeUser(in context: ModelContext) -> UserBodyProfile {
        let user = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 180, profile: .male,
            goalWeightKg: 80, environment: .gym
        )
        context.insert(user)
        return user
    }

    private func activeExercises(_ day: TrainingDay) -> [Exercise] {
        day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }
    }

    // MARK: - Speichern eines Entwurfs

    /// Entwurf mit explizit als Wiederholungen geschriebenen Burpees, einem Katalog-Plank und einem im Entwurf
    /// getauschten Crunches: nach dem Speichern steht in jeder Zeile genau die Einheit der Vorgabe.
    func testASavedDraftKeepsTheUnitOfEveryPrescription() throws {
        let context = try makeContainer().mainContext
        let burpeesReps = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 60, isTimeBased: false)
        let plank = ExerciseSpec(name: "Plank", sets: 3, repsMin: 30, repsMax: 45, restSeconds: 60)
        let burpeesSeconds = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 30, repsMax: 45, restSeconds: 60)
        var draft = PlanDraft(generated: [
            DaySpec(name: "Tag A", type: .push, sequenceIndex: 1, exercises: [burpeesReps, plank]),
            DaySpec(name: "Tag B", type: .legs, sequenceIndex: 2, exercises: [burpeesSeconds, ExerciseSpec(name: "Kniebeuge", sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90)])
        ])
        // Uebungstausch im Entwurf: Plank (Sek.) -> Crunches (Wdh.).
        let dayA = draft.days[0]
        let crunches = try XCTUnwrap(ExerciseLibraryData.byName["Crunches (BW)"])
        let swapped = ExerciseAlternativeFinder.adjustedSpec(
            replacing: plank, with: crunches, alongside: dayA.exercises.map(\.spec), experience: .intermediate
        )
        XCTAssertTrue(draft.replaceExercise(dayID: dayA.id, exerciseID: dayA.exercises[1].id, with: swapped))

        let levels = Dictionary(uniqueKeysWithValues: draft.days.map { ($0.id, PlanLoadLevel.medium) })
        guard case let .ready(result) = PlanAdoptionReadiness.evaluate(draft: draft, loadLevels: levels, explanationKey: nil) else {
            return XCTFail("der Entwurf muss uebernehmbar sein")
        }
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 2, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [], usesFixedWeekdays: false
        )
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.createPlan(
            from: input, result: result, for: makeUser(in: context), generationSource: .planBuilder, in: context
        ))

        let savedDays = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
        XCTAssertEqual(savedDays.count, 2)
        for (day, spec) in zip(savedDays, draft.resolvedDaySpecs) {
            let exercises = activeExercises(day)
            XCTAssertEqual(exercises.map(\.name), spec.exercises.map(\.name), "\(spec.name): Uebungen")
            for (exercise, exerciseSpec) in zip(exercises, spec.exercises) {
                XCTAssertEqual(exercise.isTimeBased, exerciseSpec.isTimeBased, "\(spec.name)/\(exercise.name): Einheit")
                XCTAssertEqual([exercise.repsMin, exercise.repsMax], [exerciseSpec.repsMin, exerciseSpec.repsMax], "\(spec.name)/\(exercise.name): Zahlen")
            }
        }
        let savedBurpees = savedDays.flatMap { activeExercises($0) }.filter { $0.name == "Burpees" }
        XCTAssertEqual(savedBurpees.map(\.isTimeBased).sorted { !$0 && $1 }, [false, true],
                       "dieselbe Uebung, zwei Vorgaben: einmal Wiederholungen, einmal Sekunden")
    }

    // MARK: - Neu rechnen

    func testRecalculateKeepsEveryExerciseInTheUnitOfTheCurrentPreview() throws {
        let context = try makeContainer().mainContext
        var checked = 0
        for kind in [TrainingTypeKind.bodyweight, .kettlebell, .dumbbell, .barbell] {
            for days in [2, 4] {
                let input = PlanGeneratorInput(
                    selections: [PlanGeneratorTypeSelection(kind: kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: .intermediate)],
                    equipmentPreferences: [], usesFixedWeekdays: false
                )
                let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
                    from: input, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile()
                ))
                try PlanGeneratorInstantiator.recalculate(plan, in: context)

                let stored = try XCTUnwrap(plan.generatorInput)
                let specs = PlanGenerator.generate(from: stored).days.map(\.spec).sorted { $0.sequenceIndex < $1.sequenceIndex }
                let saved = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
                XCTAssertEqual(saved.count, specs.count, "\(kind)/\(days): Tage")
                for (day, spec) in zip(saved, specs) {
                    let exercises = activeExercises(day)
                    XCTAssertEqual(exercises.map(\.name), spec.exercises.map(\.name), "\(kind)/\(days)/\(spec.name): Uebungen")
                    for (exercise, exerciseSpec) in zip(exercises, spec.exercises) {
                        checked += 1
                        XCTAssertEqual(exercise.isTimeBased, exerciseSpec.isTimeBased, "\(kind)/\(days)/\(exercise.name): Einheit nach Neu rechnen")
                        XCTAssertEqual([exercise.repsMin, exercise.repsMax], [exerciseSpec.repsMin, exerciseSpec.repsMax], "\(kind)/\(days)/\(exercise.name): Zahlen nach Neu rechnen")
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 40)
    }

    // MARK: - Anpassungs-Entwurf (geaendertes Equipment)

    private var kettlebellOnlyProfile: UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        profile.availability[.kettlebell] = .available
        profile.confirmRemainingAsUnavailable()
        return profile
    }

    /// Der Entwurf rechnet aus den gespeicherten Zeilen. Eine dort als Wiederholungen gespeicherte Burpees-Vorgabe
    /// darf im Entwurf nicht zu "10-12 Sek." werden, und die ersetzte Uebung bekommt die Einheit ihres Ziels.
    func testAdaptationDraftAndApplyKeepTheStoredUnits() throws {
        let context = try makeContainer().mainContext
        let plan = TrainingPlan(name: "Test", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Tag 1", weekday: 2, type: .legs, plan: plan)
        day.generatorSequenceIndex = 1
        context.insert(day)
        let burpees = Exercise(name: "Burpees", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 60, orderIndex: 0, isTimeBased: false, day: day)
        let squat = Exercise(name: "Kniebeuge", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 90, orderIndex: 1, day: day)
        let plank = Exercise(name: "Plank", sets: 3, repsMin: 30, repsMax: 45, restSeconds: 60, orderIndex: 2, isTimeBased: true, day: day)
        for exercise in [burpees, squat, plank] { context.insert(exercise) }

        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)
        )
        XCTAssertFalse(draft.replacements.isEmpty, "Vorbedingung: Kniebeuge muss ersetzt werden")
        let adapted = try XCTUnwrap(draft.adaptedDays.first).exercises
        XCTAssertEqual(try XCTUnwrap(adapted.first { $0.name == "Burpees" }).isTimeBased, false, "gespeicherte Wdh.-Vorgabe im Entwurf")
        XCTAssertEqual(try XCTUnwrap(adapted.first { $0.name == "Plank" }).isTimeBased, true)

        XCTAssertEqual(PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context), 1)
        let active = activeExercises(day)
        let replacement = try XCTUnwrap(active.first { $0.name == "Goblet Squat" })
        XCTAssertFalse(replacement.isTimeBased)
        XCTAssertEqual([replacement.repsMin, replacement.repsMax], [8, 12], "die reviewte Regel uebernimmt die Dosis")
        XCTAssertEqual(try XCTUnwrap(active.first { $0.name == "Burpees" }).isTimeBased, false, "unberuehrte Zeile bleibt, wie sie war")
        XCTAssertEqual(try XCTUnwrap(active.first { $0.name == "Plank" }).isTimeBased, true)
    }

    // MARK: - Backup / Wiederherstellung

    func testBackupAndRestoreKeepTheStoredUnitsAndWeekdays() async throws {
        let source = try makeContainer()
        let sourceContext = source.mainContext
        sourceContext.insert(UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 172, profile: .male,
            goalWeightKg: 74, environment: .gym
        ))
        let plan = TrainingPlan(name: "Einheiten", programType: "custom", isActive: true)
        sourceContext.insert(plan)
        let dayA = TrainingDay(name: "A", weekday: 1, type: .push, plan: plan)
        let dayB = TrainingDay(name: "B", weekday: 4, type: .legs, plan: plan)
        let dayC = TrainingDay(name: "C", weekday: 6, type: .pull, plan: plan)
        for day in [dayA, dayB, dayC] { sourceContext.insert(day) }
        let seeded: [(day: TrainingDay, name: String, repsMin: Int, repsMax: Int, timed: Bool)] = [
            (dayA, "Burpees", 10, 12, false),
            (dayA, "Plank", 30, 45, true),
            (dayB, "Burpees", 30, 45, true),
            (dayC, "Kniebeuge", 8, 10, false),
        ]
        for (index, item) in seeded.enumerated() {
            sourceContext.insert(Exercise(
                name: item.name, sets: 3, repsMin: item.repsMin, repsMax: item.repsMax,
                restSeconds: 60, orderIndex: index, isTimeBased: item.timed, day: item.day
            ))
        }
        try sourceContext.save()

        let bundle = try DataExportService.makeExport(context: sourceContext)
        let target = try makeContainer()
        let result = try await DataImportService.performImport(zipData: bundle.data, context: target.mainContext, strategy: .appendOnly)
        XCTAssertEqual(result.errorRows, 0)

        let restoredPlan = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first)
        XCTAssertEqual(Set(restoredPlan.days.map(\.weekday)), [1, 4, 6], "gewaehlte Wochentage bleiben")
        for item in seeded {
            let restoredDay = try XCTUnwrap(restoredPlan.days.first { $0.name == item.day.name })
            let restored = try XCTUnwrap(
                restoredDay.exercises.first { $0.name == item.name && $0.repsMin == item.repsMin && $0.repsMax == item.repsMax },
                "\(item.day.name)/\(item.name) \(item.repsMin)-\(item.repsMax) fehlt nach der Wiederherstellung"
            )
            XCTAssertEqual(restored.isTimeBased, item.timed, "\(item.day.name)/\(item.name): Einheit nach der Wiederherstellung")
            XCTAssertEqual(restoredDay.weekday, item.day.weekday)
        }
    }
}
#endif
