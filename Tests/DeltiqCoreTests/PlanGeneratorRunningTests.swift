import XCTest
@testable import DeltiqCore

/// Review GE1-02: der Laufplan las Erfahrung und Dauer nicht. Einsteiger bekamen Intervalle, der Tempolauf dauerte so
/// lang wie die ganze Einheit (bis 120 Minuten), die Intervalle waren immer 6 x 400 m.
final class PlanGeneratorRunningTests: XCTestCase {

    private func days(_ experience: DifficultyLevel, minutes: Int, count: Int = 3) -> [PlanGenerator.Result.GeneratedDay] {
        PlanGenerator.generate(from: PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .running, daysPerWeek: count, sessionDurationMinutes: minutes, experience: experience)],
            equipmentPreferences: [], usesFixedWeekdays: false
        )).days
    }

    private func exercises(_ experience: DifficultyLevel, minutes: Int) -> [ExerciseSpec] {
        days(experience, minutes: minutes).flatMap(\.spec.exercises)
    }

    func testBeginnersOnlyRunEasy() {
        for count in 1...5 {
            let names = days(.beginner, minutes: 60, count: count).flatMap { $0.spec.exercises.map(\.name) }
            XCTAssertEqual(Set(names), ["Easy Run"], "\(count) Tage")
        }
    }

    func testTempoStaysShortAndTheRestIsEasy() throws {
        for (experience, cap) in [(DifficultyLevel.intermediate, 20), (.advanced, 30)] {
            for minutes in [15, 45, 60, 120] {
                let day = try XCTUnwrap(days(experience, minutes: minutes).first {
                    $0.spec.exercises.contains { $0.name == "Tempo Run" }
                })
                let tempo = try XCTUnwrap(day.spec.exercises.first { $0.name == "Tempo Run" })
                XCTAssertEqual(tempo.targetDurationMinutes, min(minutes, cap), "\(experience), \(minutes) min")
                XCTAssertEqual(
                    day.spec.exercises.reduce(0) { $0 + ($1.targetDurationMinutes ?? 0) }, minutes,
                    "die Einheit bleibt so lang wie gewaehlt")
            }
        }
    }

    /// Der Tempotag teilt sich "Easy Run" mit den lockeren Tagen: ein gesperrter Tag muss trotzdem seine eigene Einheit
    /// halten, sonst kommt dieselbe Art zweimal in den Plan - auch wenn er noch aus der Zeit mit nur einem Lauf stammt.
    func testRecalculationKeepsEveryRunKindOnce() {
        let units = days(.intermediate, minutes: 45)
        for locked in [["Easy Run"], ["Tempo Run"]] {
            let stored = units.map { unit in
                let names = Set(unit.spec.exercises.map(\.name))
                let isLocked = names.contains(locked[0]) && (locked == ["Tempo Run"] || names.count == 1)
                return RecalculationAssignment.StoredDay(
                    sequenceIndex: unit.spec.sequenceIndex, isLocked: isLocked, isRecovery: false, name: unit.spec.name,
                    type: unit.spec.type, exerciseNames: isLocked ? Set(locked) : names)
            }
            XCTAssertEqual(stored.filter(\.isLocked).count, 1, "\(locked)")

            let assigned = RecalculationAssignment.assign(stored, previous: units, next: units)
            let kinds = assigned.compactMap { $0 }.map { Set($0.exercises.map(\.name)) }
            XCTAssertEqual(kinds.count, 2, "\(locked)")
            XCTAssertFalse(kinds.contains { $0.isSuperset(of: locked) && (locked == ["Tempo Run"] || $0.count == 1) },
                           "\(locked): \(kinds)")
        }
    }

    func testIntervalCountFollowsDurationAndLevel() {
        func reps(_ experience: DifficultyLevel, _ minutes: Int) -> Int? {
            exercises(experience, minutes: minutes).first { $0.name == "Intervals" }?.sets
        }
        XCTAssertEqual(reps(.intermediate, 15), 4)
        XCTAssertEqual(reps(.intermediate, 45), 6)
        XCTAssertEqual(reps(.intermediate, 90), 8)
        XCTAssertEqual(reps(.advanced, 45), 8)
    }

    // MARK: - Review GE1-04 / GE1-05: harte Laeufe nie hintereinander, auch mit Schwerpunkt

    private func week(strength: Int = 0, running: Int, focus: TrainingFocus? = nil) -> PlanGenerator.Result {
        var selections: [PlanGeneratorTypeSelection] = []
        if strength > 0 {
            selections.append(PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: strength, sessionDurationMinutes: 45, experience: .advanced))
        }
        selections.append(PlanGeneratorTypeSelection(
            kind: .running, daysPerWeek: running, sessionDurationMinutes: 45, experience: .advanced))
        return PlanGenerator.generate(from: PlanGeneratorInput(
            selections: selections, equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingFocus: focus))
    }

    private func inWeekOrder(_ result: PlanGenerator.Result) -> [PlanGenerator.Result.GeneratedDay] {
        result.days.sorted { $0.spec.sequenceIndex < $1.spec.sequenceIndex }
    }

    private func isHard(_ day: PlanGenerator.Result.GeneratedDay) -> Bool {
        day.spec.exercises.contains { $0.name == "Tempo Run" || $0.name == "Intervals" }
    }

    func testHardRunsNeverFollowEachOther() {
        for running in 2...7 {
            for strength in 0...(7 - running) {
                for focus in [nil, TrainingFocus.lowerBody] {
                    let hard = inWeekOrder(week(strength: strength, running: running, focus: focus)).map(isHard)
                    // Bei sieben Tagen folgt auf den letzten wieder der erste.
                    for index in hard.indices where index + 1 < hard.count || hard.count == 7 {
                        XCTAssertFalse(
                            hard[index] && hard[(index + 1) % hard.count],
                            "\(strength) Kraft, \(running) Laeufe, \(focus?.rawValue ?? "-"): Tag \(index + 1)")
                    }
                }
            }
        }
    }

    func testSixAndSevenRunDaysKeepThreeHardOnes() {
        XCTAssertEqual(week(running: 6).days.filter(isHard).count, 3)
        XCTAssertEqual(week(running: 7).days.filter(isHard).count, 3)
    }

    func testAWeekWithATrainingFocusIsSpreadToo() {
        let result = week(strength: 3, running: 3, focus: .upperBody)
        XCTAssertNotEqual(
            inWeekOrder(result).map { $0.spec.type == .cardio }, [false, false, false, true, true, true],
            "erst Kraft, dann alle Laeufe")
        XCTAssertEqual(result.explanationKey, "planBuilder.result.explanation.spread")
    }
}
