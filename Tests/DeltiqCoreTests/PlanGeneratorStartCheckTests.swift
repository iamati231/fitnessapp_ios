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

    /// Tests, die genau die konservativen Baender ergeben.
    private func allLow(_ intensity: FirstWeekIntensity = .comfortablyChallenging) -> BaselineAssessment {
        BaselineAssessment(
            date: Date(timeIntervalSince1970: 0), source: .guidedTest, safetyStatus: .clear,
            pushUp: PushUpAssessment(variant: .standard, cleanReps: 3),
            chairSquat: ChairSquatAssessment(cleanReps: 5, durationSeconds: 30),
            pull: PullAssessment(variant: .pullUp, cleanReps: 2),
            plank: PlankAssessment(seconds: 15),
            desiredFirstWeekIntensity: intensity)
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

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(allLow(.veryEasy), to: built, input: builtInput))

        XCTAssertEqual(checked.input.baselineBands, .conservative)
        XCTAssertNotEqual(specs(checked.result), specs(built))
    }

    func testACheckThatLeavesADayWithoutExercisesYieldsNoPlan() {
        // Netz: hier erzwungen mit einem Langhantel-Plan ohne Langhantel.
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingGoal: .strength,
            baselineBands: .conservative,
            equipmentProfile: UserEquipmentProfile(availability: [.barbell: .unavailable]))
        let generated = PlanGenerator.generate(from: input)
        XCTAssertTrue(generated.days.isEmpty || generated.days.contains { $0.spec.exercises.isEmpty })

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

    func testACheckThatChangesNothingKeepsTheBuiltPlanWithItsEdits() throws {
        XCTAssertEqual(BaselineAssessmentEvaluator.evaluate(allLow()), .conservative)
        // Eigene Aenderung im Baukasten: letzter Tag gestrichen.
        let edited = PlanGenerator.Result(days: Array(PlanGenerator.generate(from: builtInput).days.dropLast()))

        let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(allLow(), to: edited, input: builtInput))

        XCTAssertEqual(specs(checked.result), specs(edited))
    }
}
