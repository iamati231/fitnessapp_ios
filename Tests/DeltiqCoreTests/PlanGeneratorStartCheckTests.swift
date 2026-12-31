import XCTest
@testable import DeltiqCore

/// Ein im Onboarding gebauter Baukasten-Plan wird 1:1 gespeichert. Kommt der Start-Check erst danach, muss der Plan ihm
/// folgen (`PlanGenerator.applyingStartCheck`).
final class PlanGeneratorStartCheckTests: XCTestCase {

    /// Wie der Builder ohne Check: konservative Baender, kein Wunsch fuer die erste Woche.
    private let builtInput = PlanGeneratorInput(
        selections: [PlanGeneratorTypeSelection(
            kind: .bodyweight, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
        equipmentPreferences: [.bodyweight],
        usesFixedWeekdays: true,
        fixedWeekdays: [2, 4, 6],
        trainingGoal: .strength,
        baselineBands: .conservative,
        equipmentProfile: UserEquipmentProfile(),
        experienceTrack: .starter,
        activeRecoveryDays: 1,
        trainingFocus: .upperBody
    )

    /// Beschwerden gemeldet: alle Baender "sehr niedrig".
    private let complaints = BaselineAssessment(
        date: Date(timeIntervalSince1970: 0), source: .selfAssessment, safetyStatus: .flagged)

    /// Wie der Check hinter dem Link auf der Plan-Seite: eine Selbsteinschaetzung, hier ausser der Sicherheitsfrage
    /// hoechstens zu Beinen oder Zug beantwortet.
    private func selfCheck(
        legs: SelfAssessmentAnswer? = nil, pull: SelfAssessmentAnswer? = nil,
        intensity: FirstWeekIntensity = .comfortablyChallenging
    ) -> BaselineAssessment {
        BaselineAssessment(
            date: Date(timeIntervalSince1970: 0), source: .selfAssessment, safetyStatus: .clear,
            legsSelfAssessment: legs, pullSelfAssessment: pull, desiredFirstWeekIntensity: intensity)
    }

    /// Eine Aenderung wie im Baukasten (`PlanBuilderView`): Entwurf aus dem erzeugten Plan, aendern, zurueck als Ergebnis.
    private func editing(
        _ result: PlanGenerator.Result, _ edit: (inout PlanDraft) throws -> Void
    ) throws -> PlanGenerator.Result {
        var draft = PlanDraft(generated: specs(result))
        let levels = Dictionary(uniqueKeysWithValues: zip(draft.days.map(\.id), result.days.map(\.loadLevel)))
        try edit(&draft)
        return try XCTUnwrap(PlanDraftResultAdapter.makeResult(from: draft, loadLevels: levels, explanationKey: nil))
    }

    /// Der Uebungstausch wie im Dialog: angeboten wird nur, was die Baender des Baukastens erlauben. Getauscht wird die
    /// erste Uebung, fuer die es ein Angebot gibt, das `wanted` erfuellt; zurueck kommt auch dessen Name.
    private func swappingExercise(
        in result: PlanGenerator.Result, input: PlanGeneratorInput,
        wanted: (ExerciseTemplateSpec) -> Bool = { _ in true }
    ) throws -> (result: PlanGenerator.Result, name: String) {
        let experience = try XCTUnwrap(input.selections.first).experience
        var name: String?
        let edited = try editing(result) { draft in
            for day in draft.days {
                let siblings = day.exercises.map(\.spec)
                for exercise in day.exercises {
                    let offered = ExerciseAlternativeFinder.alternatives(
                        for: exercise.spec.name, equipmentPool: input.equipmentPreferences,
                        maxExperience: experience, profile: input.equipmentProfile,
                        baselineBands: input.baselineBands, alongside: siblings)
                    guard let alternative = offered.first(where: wanted) else { continue }
                    let adjusted = ExerciseAlternativeFinder.adjustedSpec(
                        replacing: exercise.spec, with: alternative, alongside: siblings, experience: experience)
                    XCTAssertTrue(draft.replaceExercise(dayID: day.id, exerciseID: exercise.id, with: adjusted))
                    name = alternative.name
                    return
                }
            }
        }
        return (edited, try XCTUnwrap(name, "Der Dialog bietet keinen passenden Tausch an"))
    }

    private func specs(_ result: PlanGenerator.Result) -> [DaySpec] {
        result.days.map(\.spec)
    }

    func testTheBuiltPlanFollowsALaterCheck() throws {
        let built = PlanGenerator.generate(from: builtInput)

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(complaints, to: built, input: builtInput))

        // Nur Baender und Wunsch aendern sich - Trainingsarten, Tage, Wochentage, Geraete usw. bleiben.
        XCTAssertEqual(checked.input, PlanGeneratorInput(
            selections: builtInput.selections,
            equipmentPreferences: [.bodyweight],
            usesFixedWeekdays: true,
            fixedWeekdays: [2, 4, 6],
            trainingGoal: .strength,
            baselineBands: BaselineAssessmentEvaluator.evaluate(complaints),
            baselineSafetyStatus: .flagged,
            equipmentProfile: UserEquipmentProfile(),
            experienceTrack: .starter,
            firstWeekIntensity: .comfortablyChallenging,
            activeRecoveryDays: 1,
            trainingFocus: .upperBody
        ))
        XCTAssertEqual(specs(checked.result), specs(PlanGenerator.generate(from: checked.input)))
        XCTAssertNotEqual(specs(checked.result), specs(built))
    }

    func testAGentleFirstWeekAloneRecalculatesToo() throws {
        let built = PlanGenerator.generate(from: builtInput)

        let checked = try XCTUnwrap(
            PlanGenerator.applyingStartCheck(selfCheck(intensity: .veryEasy), to: built, input: builtInput))

        XCTAssertEqual(checked.input.firstWeekIntensity, .veryEasy)
        XCTAssertEqual(specs(checked.result), specs(PlanGenerator.generate(from: checked.input)))
        XCTAssertNotEqual(specs(checked.result), specs(built))
    }

    func testACheckOnAPlanWithoutAnyDayYieldsNoPlan() {
        // Netz: hier erzwungen mit einem Langhantel-Plan ohne Langhantel, es entsteht gar kein Tag.
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingGoal: .strength,
            baselineBands: .conservative,
            equipmentProfile: UserEquipmentProfile(availability: [.barbell: .unavailable]))
        let generated = PlanGenerator.generate(from: input)
        XCTAssertTrue(generated.days.isEmpty)

        XCTAssertNil(PlanGenerator.applyingStartCheck(complaints, to: generated, input: input))
    }

    func testACheckThatDropsAWholeTrainingTypeYieldsNoPlan() {
        // Nur eine Trap-Bar: mit "sehr niedrig" bleibt keine Langhantel-Uebung, die Kraft-Tage fielen still weg.
        var availability = Dictionary(uniqueKeysWithValues: EquipmentItem.allCases.map {
            ($0, EquipmentAvailability.unavailable)
        })
        availability[.trapBar] = .available
        let input = PlanGeneratorInput(
            selections: [
                PlanGeneratorTypeSelection(
                    kind: .barbell, daysPerWeek: 2, sessionDurationMinutes: 45, experience: .intermediate),
                PlanGeneratorTypeSelection(
                    kind: .running, daysPerWeek: 1, sessionDurationMinutes: 30, experience: .intermediate),
            ],
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingGoal: .hybrid,
            baselineBands: .conservative,
            equipmentProfile: UserEquipmentProfile(availability: availability, counts: [.trapBar: 1]))
        let built = PlanGenerator.generate(from: input)
        XCTAssertEqual(built.days.count, 3)

        XCTAssertNil(PlanGenerator.applyingStartCheck(complaints, to: built, input: input))
    }

    func testASelfCheckThatChangesNothingKeepsTheSwappedExercise() throws {
        let built = PlanGenerator.generate(from: builtInput)
        let edited = try swappingExercise(in: built, input: builtInput).result
        XCTAssertNotEqual(specs(edited), specs(built))

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(selfCheck(), to: edited, input: builtInput))

        XCTAssertEqual(specs(checked.result), specs(edited))
        // Die Werte des Checks gelten trotzdem, etwa fuer ein spaeteres "Neu rechnen".
        XCTAssertEqual(checked.input.baselineBands, BaselineAssessmentEvaluator.evaluate(selfCheck()))
    }

    /// Drei Lauftage und eine Aktive Erholung, der erste Tag danach im Baukasten verschoben.
    private func runningPlanWithAMovedDay() throws -> (input: PlanGeneratorInput, edited: PlanGenerator.Result) {
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .running, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .advanced)],
            equipmentPreferences: [], usesFixedWeekdays: false, trainingGoal: .endurance,
            baselineBands: .conservative, equipmentProfile: UserEquipmentProfile(), activeRecoveryDays: 1)
        let built = PlanGenerator.generate(from: input)
        let edited = try editing(built) { draft in
            XCTAssertTrue(draft.moveDay(draft.days[0].id, toIndex: 2))
        }
        XCTAssertNotEqual(specs(edited), specs(built))
        return (input, edited)
    }

    func testAClearCheckKeepsARunningPlanWithAMovedDay() throws {
        let (input, edited) = try runningPlanWithAMovedDay()

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(selfCheck(), to: edited, input: input))

        XCTAssertEqual(specs(checked.result), specs(edited))
    }

    func testComplaintsRecalculateARunningPlan() throws {
        // Die Laeufe werden entschaerft: neu gerechnet, die Aenderung am Plan geht dabei verloren wie beim Kraftplan.
        let (input, edited) = try runningPlanWithAMovedDay()

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(complaints, to: edited, input: input))

        XCTAssertEqual(specs(checked.result), specs(PlanGenerator.generate(from: checked.input)))
        let runs = specs(checked.result)
            .filter { !ActiveRecoveryDay.isRecoveryDay($0) }.flatMap(\.exercises)
        XCTAssertEqual(runs.map(\.name), ["Easy Run", "Easy Run", "Easy Run"])
    }

    func testTheSameCheckAgainKeepsTheEditedPlan() throws {
        // "Check wiederholen": der Baukasten rechnete schon mit diesem Check, seine Uebungen sind bereits dosiert.
        let input = builtInput.withStartCheck(
            bands: BaselineAssessmentEvaluator.evaluate(complaints), safetyStatus: .flagged,
            firstWeekIntensity: .comfortablyChallenging)
        let built = PlanGenerator.generate(from: input)
        let edited = try editing(built) { draft in
            XCTAssertTrue(draft.moveDay(draft.days[0].id, toIndex: 2))
        }
        XCTAssertNotEqual(specs(edited), specs(built))

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(complaints, to: edited, input: input))

        XCTAssertEqual(specs(checked.result), specs(edited))
    }

    func testACheckThatWouldDoseAnInsertedExerciseRecalculates() throws {
        // Gym (unbestaetigt), Starter, 1 x 15 Minuten, Muskelaufbau: der erste Vorschlag hat keine Zuguebung.
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false)
        guard case .generated(let plan) = OnboardingPlanRecommender.generate(OnboardingPlanRequest(
            goal: .hypertrophy, track: .starter, days: 1, environment: .gym, equipmentContext: context,
            confirmedLegacyEquipment: [], enduranceModality: nil, sessionMinutes: 15))
        else { return XCTFail("Kein Plan") }
        XCTAssertFalse(specs(plan.result).flatMap(\.exercises).contains {
            ExerciseLibraryData.byName[$0.name]?.primaryMuscle == .back
        })
        let check = selfCheck(pull: .unsureNoCleanRep)
        let bands = BaselineAssessmentEvaluator.evaluate(check)
        // An der erzeugten Woche aendert der Check nichts ...
        XCTAssertEqual(
            specs(PlanGenerator.generate(from: plan.input.withStartCheck(
                bands: bands, safetyStatus: .clear, firstWeekIntensity: .comfortablyChallenging))),
            specs(plan.result))
        // ... ein neuer Vorschlag kann aber eine Zuguebung mit den normalen Saetzen bringen (hier fest eingesetzt).
        let row = try XCTUnwrap(PlanGenerator.strengthPool(
            for: plan.input.selections[0], baselineBands: plan.input.baselineBands,
            equipmentProfile: plan.input.equipmentProfile
        ).first { $0.primaryMuscle == .back && ExerciseAlternativeFinder.meetsBaseline($0, bands: bands) })
        let edited = try editing(plan.result) { draft in
            let day = draft.days[0]
            let replaced = day.exercises[0]
            let spec = ExerciseAlternativeFinder.adjustedSpec(
                replacing: replaced.spec, with: row, alongside: day.exercises.map(\.spec), experience: .beginner)
            XCTAssertEqual(spec.sets, 3)
            XCTAssertEqual(spec.targetRir, 2)
            XCTAssertTrue(draft.replaceExercise(dayID: day.id, exerciseID: replaced.id, with: spec))
        }

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(check, to: edited, input: plan.input))

        XCTAssertEqual(specs(checked.result), specs(PlanGenerator.generate(from: checked.input)))
    }

    func testACheckKeepsAnEditedBarbellPlanThatTrainsTheBasics() throws {
        // Wiedereinsteiger, nur Langhantel: die Grunduebungen (`barbellBasicNames`) waehlt der Generator auch bei
        // "Beine sehr niedrig" - der Check schliesst sie nicht aus, die Aenderung am Plan bleibt.
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .beginner)],
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingGoal: .strength,
            baselineBands: .conservative, experienceTrack: .returner)
        let built = PlanGenerator.generate(from: input)
        XCTAssertTrue(specs(built).flatMap(\.exercises).contains { $0.name == "Back Squat" })
        let edited = try editing(built) { draft in
            XCTAssertTrue(draft.moveDay(draft.days[0].id, toIndex: 2))
        }
        XCTAssertNotEqual(specs(edited), specs(built))

        let checked = try XCTUnwrap(
            PlanGenerator.applyingStartCheck(selfCheck(legs: .unsureNoCleanRep), to: edited, input: input))

        XCTAssertEqual(specs(checked.result), specs(edited))
    }

    func testASelfCheckThatExcludesASwappedExerciseRecalculates() throws {
        // Wiedereinsteiger am Kabelzug: "Zug geht nicht" schliesst Uebungen aus, die erzeugte Woche bleibt dabei aber
        // gleich. Eine davon hat der Nutzer selbst eingetauscht.
        let gym = UserEquipmentProfile(
            availability: Dictionary(uniqueKeysWithValues: EquipmentItem.allCases.map { ($0, .available) }),
            counts: Dictionary(uniqueKeysWithValues: EquipmentItem.allCases.map { ($0, 2) }))
        let selection = PlanGeneratorTypeSelection(
            kind: .cable, daysPerWeek: 1, sessionDurationMinutes: 45, experience: .advanced)
        let input = PlanGeneratorInput(
            selections: [selection], equipmentPreferences: [.cable], usesFixedWeekdays: false, trainingGoal: .strength,
            baselineBands: .conservative, equipmentProfile: gym, experienceTrack: .returner)
        let check = selfCheck(pull: .unsureNoCleanRep)
        let bands = BaselineAssessmentEvaluator.evaluate(check)
        let built = PlanGenerator.generate(from: input)
        XCTAssertEqual(
            specs(PlanGenerator.generate(from: input.withStartCheck(
                bands: bands, safetyStatus: .clear, firstWeekIntensity: .comfortablyChallenging))),
            specs(built))
        let stillAllowed = Set(PlanGenerator.strengthPool(
            for: selection, baselineBands: bands, equipmentProfile: gym).map(\.name))
        let swapped = try swappingExercise(in: built, input: input) { !stillAllowed.contains($0.name) }

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(check, to: swapped.result, input: input))

        XCTAssertFalse(specs(checked.result).flatMap(\.exercises).map(\.name).contains(swapped.name))
    }
}
