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
}
