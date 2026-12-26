import XCTest
@testable import DeltiqCore

/// Der Langhantel-Katalog hat fuer Brust, Ruecken und Beine keine Anfaengeruebung. Anfaenger (auch ohne Start-Check)
/// und "sehr niedrig" bekamen deshalb nur Arm- und Schulteruebungen. Gefuellt wird die Luecke mit
/// `PlanGenerator.barbellBasicNames`, mit mindestens einer Wiederholung mehr Reserve.
final class PlanGeneratorEmptiedPoolTests: XCTestCase {

    private let allVeryLow = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)
    private let legsVeryLow = BaselineBands(push: .low, legs: .veryLow, pull: .low, core: .low, cardio: .unknown)

    private func input(
        days: Int = 3, experience: DifficultyLevel = .beginner, bands: BaselineBands? = nil,
        equipment: Set<Equipment> = [.barbell], profile: UserEquipmentProfile? = nil, track: ExperienceTrack? = nil
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: days, sessionDurationMinutes: 45, experience: experience,
                equipmentPool: equipment.count > 1 ? equipment : nil)],
            equipmentPreferences: equipment, usesFixedWeekdays: false, trainingGoal: .strength,
            baselineBands: bands, equipmentProfile: profile, experienceTrack: track
        )
    }

    private func week(_ input: PlanGeneratorInput) -> [DaySpec] {
        PlanGenerator.generate(from: input).days.map(\.spec)
    }

    private func names(_ week: [DaySpec]) -> Set<String> {
        Set(week.flatMap(\.exercises).map(\.name))
    }

    private func primaryMuscles(_ day: DaySpec) -> Set<MuscleGroup> {
        Set(day.exercises.compactMap { ExerciseLibraryData.byName[$0.name]?.primaryMuscle })
    }

    func testBarbellOnlyBeginnersAndVeryLowTrainTheBasics() {
        let cases: [(Int, DifficultyLevel, BaselineBands?)] = [
            (3, .beginner, nil), (3, .beginner, .conservative), (3, .beginner, allVeryLow),
            (4, .intermediate, allVeryLow),
        ]
        for (days, experience, bands) in cases {
            let input = input(days: days, experience: experience, bands: bands)
            let result = PlanGenerator.generate(from: input)
            let week = result.days.map(\.spec)
            let label = "\(days) Tage, \(experience), \(String(describing: bands))"

            XCTAssertTrue(PlanGenerator.barbellBasicNames.isSubset(of: names(week)), "\(label): \(names(week).sorted())")
            XCTAssertFalse(
                names(week).contains { ExerciseLibraryData.byName[$0]?.difficultyLevel == .advanced }, label)
            XCTAssertGreaterThan(Set(week.map { Set($0.exercises.map(\.name)) }).count, 1, "\(label): Tage gleich")
            // Generator und Qualitaetsbericht sehen denselben Pool.
            XCTAssertEqual(PlanQualityAnalyzer.analyze(result, input: input).issues.map(\.code), [], label)
        }
    }

    func testLegsVeryLowStillGivesEveryLowerDayALegExercise() {
        let week = week(input(days: 4, experience: .intermediate, bands: legsVeryLow))

        let legs: Set<MuscleGroup> = [.quads, .hamstrings, .glutes, .calves]
        let lowerDays = week.filter { $0.type == .lower }
        XCTAssertEqual(lowerDays.count, 2)
        for day in lowerDays {
            XCTAssertFalse(primaryMuscles(day).isDisjoint(with: legs), "\(day.name) ohne Bein-Uebung")
        }
        XCTAssertTrue(["Back Squat", "Romanian Deadlift"].allSatisfy(names(week).contains))
    }

    func testTheBasicsStayGentle() {
        func doses(_ input: PlanGeneratorInput, basics: Bool) -> Set<String> {
            Set(week(input).flatMap(\.exercises)
                .filter { PlanGenerator.barbellBasicNames.contains($0.name) == basics }
                .map { "\($0.sets)x RIR \($0.targetRir)" })
        }
        // Kraftziel, Anfaenger: 3 Saetze, RIR 1. Lueckenfueller eine Wiederholung mehr Reserve, auch ohne Check.
        XCTAssertEqual(doses(input(), basics: true), ["3x RIR 2.0"])
        XCTAssertEqual(doses(input(), basics: false), ["3x RIR 1.0"])
        // Sehr niedrig und Wiedereinstieg: die gewohnte Dosis, nicht zusaetzlich gedrosselt.
        XCTAssertEqual(doses(input(bands: allVeryLow), basics: true), ["2x RIR 2.0"])
        XCTAssertEqual(doses(input(track: .returner), basics: true), ["2x RIR 2.0"])
        XCTAssertEqual(doses(input(track: .returner), basics: false), ["2x RIR 2.0"])
        // Wer die Uebungen regulaer bekommt, wird nicht gedrosselt.
        XCTAssertEqual(doses(input(experience: .intermediate), basics: true), ["3x RIR 1.0"])
    }

    func testThePlanBuildersBarbellOnlySelectionGetsTheBasics() {
        let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
            goal: .strength, enduranceModality: nil, totalDaysPerWeek: 3, sessionDurationMinutes: 45,
            experience: .beginner, equipmentPreferences: [.barbell])

        let week = week(PlanGeneratorInput(
            selections: selections, equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingGoal: .strength))

        XCTAssertTrue(PlanGenerator.barbellBasicNames.isSubset(of: names(week)), "\(names(week).sorted())")
    }

    /// In AMRAP/EMOM greift keine Dosierung - die Grunduebungen duerfen dort nicht landen.
    func testBarbellPlansNeverGetATimeFormat() {
        for format in WorkoutTimeFormat.allCases {
            let selection = PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .beginner, timeFormat: format)

            let week = week(PlanGeneratorInput(
                selections: [selection], equipmentPreferences: [.barbell], usesFixedWeekdays: false))

            XCTAssertTrue(week.allSatisfy { $0.timeFormat == nil }, "\(format)")
        }
    }

    func testWithOtherEquipmentSelectedNoBasicIsAdded() {
        for other in [Equipment.bodyweight, .dumbbell] {
            let mixed = week(input(bands: allVeryLow, equipment: [.barbell, other]))

            XCTAssertTrue(names(mixed).isDisjoint(with: PlanGenerator.barbellBasicNames), "\(other): \(names(mixed).sorted())")
        }
    }

    func testTheBasicsStillNeedTheirEquipment() {
        var availability = Dictionary(uniqueKeysWithValues: EquipmentItem.allCases.map {
            ($0, EquipmentAvailability.unavailable)
        })
        availability[.barbell] = .available
        let barbellOnly = UserEquipmentProfile(availability: availability, counts: [.barbell: 1])

        let names = names(week(input(bands: allVeryLow, profile: barbellOnly)))

        // Ohne Rack keine Kniebeuge, ohne Bank kein Bankdruecken.
        XCTAssertTrue(names.isDisjoint(with: ["Back Squat", "Bench Press"]), "\(names.sorted())")
        XCTAssertTrue(
            ["Barbell Bent-Over Row", "Standing Overhead Press", "Romanian Deadlift"].allSatisfy(names.contains),
            "\(names.sorted())")
    }

    func testTheBasicsAreOrdinaryBarbellExercises() throws {
        for name in PlanGenerator.barbellBasicNames {
            let spec = try XCTUnwrap(ExerciseLibraryData.byName[name], name)
            XCTAssertEqual(spec.equipment, .barbell, name)
            XCTAssertNotEqual(spec.difficultyLevel, .advanced, name)
            XCTAssertNil(spec.baselineMinBand, name)
        }
    }
}
