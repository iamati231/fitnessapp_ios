import XCTest
@testable import DeltiqCore

/// Review GE1-01: ab 4 Tagen ist jeder Tag ein Split-Tag. Vorher holte die Auswahl ab der 4. Uebung jeden uebrigen
/// Muskel: ein Push-Tag trainierte auch Ruecken und Beine, und kein Muskel hatte einen Ruhetag.
final class PlanGeneratorSplitTests: XCTestCase {

    private let studio: Set<Equipment> = [.barbell, .dumbbell, .machine, .cable, .bodyweight]

    private func days(
        _ count: Int, goal: TrainingGoal, equipment: Set<Equipment>, focus: TrainingFocus? = nil
    ) -> [PlanGenerator.Result.GeneratedDay] {
        PlanGenerator.generate(from: PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: count, sessionDurationMinutes: 60, experience: .advanced,
                equipmentPool: equipment)],
            equipmentPreferences: equipment,
            usesFixedWeekdays: false,
            trainingGoal: goal,
            trainingFocus: focus
        )).days
    }

    private func muscles(_ day: PlanGenerator.Result.GeneratedDay) -> Set<MuscleGroup> {
        Set(day.spec.exercises.compactMap { ExerciseLibraryData.byName[$0.name]?.primaryMuscle })
    }

    func testSplitDaysKeepToTheirOwnMuscles() throws {
        let own: [DayType: Set<MuscleGroup>] = [
            .push: [.chest, .shoulders, .triceps],
            .pull: [.back, .biceps],
            .legs: [.quads, .hamstrings, .glutes, .calves],
            .lower: [.quads, .hamstrings, .glutes, .calves],
            .upper: [.chest, .back, .shoulders, .biceps, .triceps]
        ]
        for goal in [TrainingGoal.hypertrophy, .strength] {
            for count in [4, 5, 6] {
                for day in days(count, goal: goal, equipment: studio) {
                    // Rumpf kommt als Ergaenzung der Wochenabdeckung dazu.
                    let foreign = muscles(day).subtracting(try XCTUnwrap(own[day.spec.type])).subtracting([.core])
                    XCTAssertEqual(foreign, [], "\(goal), \(count) Tage, \(day.spec.type): \(day.spec.exercises.map(\.name))")
                    XCTAssertGreaterThanOrEqual(day.spec.exercises.count, 5, "\(count) Tage, \(day.spec.type)")
                }
            }
        }
    }

    /// Schwerpunkt-Uebungen stehen an den Gegentagen dazu; die Tage der eigenen Region bleiben rein.
    func testFocusKeepsItsOwnDaysToTheirMuscles() {
        let lower: Set<MuscleGroup> = [.quads, .hamstrings, .glutes, .calves, .adductors, .core]
        for count in [4, 5, 6] {
            for day in days(count, goal: .hypertrophy, equipment: studio, focus: .lowerBody)
            where day.spec.type == .legs || day.spec.type == .lower {
                XCTAssertEqual(muscles(day).subtracting(lower), [], "\(count) Tage, \(day.spec.exercises.map(\.name))")
            }
        }
    }

    func testPullDaysHaveMoreBackThanBicepsWork() {
        for day in days(6, goal: .hypertrophy, equipment: studio) where day.spec.type == .pull {
            let trained = day.spec.exercises.compactMap { ExerciseLibraryData.byName[$0.name]?.primaryMuscle }
            XCTAssertGreaterThan(
                trained.filter { $0 == .back }.count, trained.filter { $0 == .biceps }.count,
                "\(day.spec.exercises.map(\.name))")
        }
    }

    func testSmallMusclesAreNotStacked() {
        for count in [4, 5, 6] {
            for day in days(count, goal: .hypertrophy, equipment: studio) {
                let trained = day.spec.exercises.compactMap { ExerciseLibraryData.byName[$0.name] }
                let names = day.spec.exercises.map(\.name)
                XCTAssertLessThanOrEqual(trained.filter { $0.primaryMuscle == .biceps }.count, 2, "\(names)")
                XCTAssertLessThanOrEqual(trained.filter { $0.primaryMuscle == .triceps }.count, 2, "\(names)")
                XCTAssertLessThanOrEqual(trained.filter { $0.primaryMuscle == .calves }.count, 1, "\(names)")
                XCTAssertLessThanOrEqual(
                    trained.filter { $0.primaryMuscle == .back && $0.planPattern == .verticalPull }.count, 2, "\(names)")
            }
        }
    }

    /// Review GE1-08: Oben, Oben, Unten, Unten liesse keinem Muskel einen Ruhetag.
    func testSameSplitDaysDoNotFollowEachOther() {
        for count in [4, 5, 6] {
            for minutes in [45, 60] {
                let types = PlanGenerator.generate(from: PlanGeneratorInput(
                    selections: [PlanGeneratorTypeSelection(
                        kind: .barbell, daysPerWeek: count, sessionDurationMinutes: minutes, experience: .advanced,
                        equipmentPool: studio)],
                    equipmentPreferences: studio, usesFixedWeekdays: false, trainingGoal: .hypertrophy
                )).days.map(\.spec.type)
                for (first, second) in zip(types, types.dropFirst()) {
                    XCTAssertNotEqual(first, second, "\(count) Tage, \(minutes) min: \(types)")
                }
            }
        }
    }

    /// Gibt das Geraet fuer den Split zu wenig her, fuellen die uebrigen Muskeln den Tag.
    func testNarrowEquipmentStillFillsTheDay() {
        for day in days(6, goal: .hypertrophy, equipment: [.kettlebell]) {
            XCTAssertGreaterThanOrEqual(day.spec.exercises.count, 5, "\(day.spec.type)")
        }
    }

    /// Review GE1-07: eine kurze Einheit an 1-2 Tagen trainiert Beine, Druecken und Ziehen, nicht nur den Oberkoerper.
    func testShortPlansTrainTheLegsOnEveryDay() {
        let legs: Set<MuscleGroup> = [.quads, .hamstrings, .glutes]
        let push: Set<MuscleGroup> = [.chest, .shoulders, .triceps]
        let pull: Set<MuscleGroup> = [.back, .biceps]
        let setups: [(TrainingTypeKind, Set<Equipment>)] = [(.machine, studio), (.bodyweight, [.bodyweight])]
        for (kind, equipment) in setups {
            for count in [1, 2] {
                for minutes in [15, 20] {
                    for experience in DifficultyLevel.allCases {
                        let result = PlanGenerator.generate(from: PlanGeneratorInput(
                            selections: [PlanGeneratorTypeSelection(
                                kind: kind, daysPerWeek: count, sessionDurationMinutes: minutes,
                                experience: experience, equipmentPool: equipment)],
                            equipmentPreferences: equipment, usesFixedWeekdays: false, trainingGoal: .hypertrophy))
                        let label = "\(kind), \(count) Tage, \(minutes) min, \(experience): "
                            + "\(result.days.map { $0.spec.exercises.map(\.name) })"
                        for day in result.days { XCTAssertFalse(muscles(day).isDisjoint(with: legs), label) }
                        // Druecken und Ziehen zaehlen fuer die Woche: die Abdeckung darf sie auf die Tage verteilen.
                        let week = result.days.reduce(into: Set<MuscleGroup>()) { $0.formUnion(muscles($1)) }
                        XCTAssertFalse(week.isDisjoint(with: push), label)
                        // Ein Tag mit zwei Uebungen hat nur Platz fuer Beine und Druecken.
                        if count == 2 || result.days.contains(where: { $0.spec.exercises.count >= 3 }),
                           kind != .bodyweight {
                            XCTAssertFalse(week.isDisjoint(with: pull), label)
                        }
                    }
                }
            }
        }
    }
}
