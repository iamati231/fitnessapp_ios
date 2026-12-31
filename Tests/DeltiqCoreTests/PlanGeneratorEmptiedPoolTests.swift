import XCTest
@testable import DeltiqCore

/// Der Katalog hat mit der Langhantel keine Anfaengeruebung fuer Brust, Ruecken und Beine, mit der Kettlebell keine
/// fuer Brust, Ruecken und Gesaess. Anfaenger (auch ohne Start-Check) und "sehr niedrig" bekamen deshalb nur einen
/// Teil des Koerpers. Gefuellt wird die Luecke mit `barbellBasicNames` bzw. `kettlebellBasicNames`, mit mindestens
/// einer Wiederholung mehr Reserve.
final class PlanGeneratorEmptiedPoolTests: XCTestCase {

    private let allVeryLow = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)
    private let legsVeryLow = BaselineBands(push: .low, legs: .veryLow, pull: .low, core: .low, cardio: .unknown)

    private func input(
        days: Int = 3, experience: DifficultyLevel = .beginner, bands: BaselineBands? = nil,
        equipment: Set<Equipment> = [.barbell], profile: UserEquipmentProfile? = nil, track: ExperienceTrack? = nil,
        kind: TrainingTypeKind = .barbell
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: experience,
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

    private func kettlebellInput(
        days: Int = 3, experience: DifficultyLevel = .beginner, bands: BaselineBands? = nil,
        profile: UserEquipmentProfile? = nil
    ) -> PlanGeneratorInput {
        input(days: days, experience: experience, bands: bands, equipment: [.kettlebell], profile: profile,
              kind: .kettlebell)
    }

    /// Saetze und Reserve ausserhalb der Zeitformat-Tage, getrennt nach Grunduebung oder nicht.
    private func kettlebellDoses(_ input: PlanGeneratorInput, basics: Bool) -> Set<String> {
        Set(week(input).filter { $0.timeFormat == nil }.flatMap(\.exercises)
            .filter { PlanGenerator.kettlebellBasicNames.contains($0.name) == basics }
            .map { "\($0.sets)x RIR \($0.targetRir)" })
    }

    func testKettlebellOnlyBeginnersAndVeryLowGetRowAndFloorPress() {
        let cases: [(Int, DifficultyLevel, BaselineBands?)] = [
            (1, .beginner, nil), (3, .beginner, nil), (3, .beginner, .conservative), (3, .beginner, allVeryLow),
            (4, .intermediate, allVeryLow),
        ]
        for (days, experience, bands) in cases {
            let input = kettlebellInput(days: days, experience: experience, bands: bands)
            let result = PlanGenerator.generate(from: input)
            let week = result.days.map(\.spec)
            let label = "\(days) Tage, \(experience), \(String(describing: bands)): \(names(week).sorted())"

            XCTAssertTrue(
                PlanGenerator.kettlebellBasicNames.isSubset(of: names(week.filter { $0.timeFormat == nil })), label)
            // Der Swing gehoert nicht dazu (Nutzerentscheidung), die Hueftbeuge bleibt damit offen.
            XCTAssertFalse(names(week).contains("Kettlebell Swing"), label)
            // Im EMOM greift keine Dosierung - die Grunduebungen duerfen dort nicht landen.
            XCTAssertTrue(
                names(week.filter { $0.timeFormat != nil }).isDisjoint(with: PlanGenerator.kettlebellBasicNames), label)
            XCTAssertEqual(PlanQualityAnalyzer.analyze(result, input: input).issues.map(\.code), [], label)
            // ... und der Builder sagt, dass fuer die Hueftbeuge keine Uebung dabei ist.
            let notices = PlanCoverageNotice.notices(for: result, input: input)
            XCTAssertTrue(
                notices.contains { $0.subject == .pattern(.hipDominant) && $0.cause == .catalog },
                "\(label): \(notices.map(\.id))")
        }
    }

    func testTheKettlebellBasicsStayGentle() {
        XCTAssertEqual(kettlebellDoses(kettlebellInput(), basics: true), ["3x RIR 2.0"])
        // Ohne EMOM (zu wenige Uebungen dafuer, Review GE1-09) ist der dritte Tag ein gewoehnlicher, die Wochenabdeckung
        // ergaenzt dort auch mit zwei Saetzen.
        XCTAssertEqual(kettlebellDoses(kettlebellInput(), basics: false), ["3x RIR 1.0", "2x RIR 1.0"])
        XCTAssertEqual(kettlebellDoses(kettlebellInput(bands: allVeryLow), basics: true), ["2x RIR 2.0"])
        XCTAssertEqual(kettlebellDoses(kettlebellInput(experience: .intermediate), basics: true), ["3x RIR 1.0"])
    }

    func testOnlyPullVeryLowStillRows() {
        let pullVeryLow = BaselineBands(push: .low, legs: .low, pull: .veryLow, core: .low, cardio: .unknown)
        let week = week(kettlebellInput(experience: .intermediate, bands: pullVeryLow))

        XCTAssertTrue(names(week).contains("Kettlebell Single-Arm Row"), "\(names(week).sorted())")
        XCTAssertEqual(
            Set(week.flatMap(\.exercises).filter { $0.name == "Kettlebell Single-Arm Row" }.map(\.sets)), [2])
    }

    /// Eine einzelne Kettlebell reicht fuer beide Grunduebungen.
    func testOneKettlebellIsEnoughForTheBasics() {
        var availability = Dictionary(uniqueKeysWithValues: EquipmentItem.allCases.map {
            ($0, EquipmentAvailability.unavailable)
        })
        availability[.kettlebell] = .available
        let oneKettlebell = UserEquipmentProfile(availability: availability, counts: [.kettlebell: 1])

        let names = names(week(kettlebellInput(profile: oneKettlebell)))

        XCTAssertTrue(PlanGenerator.kettlebellBasicNames.isSubset(of: names), "\(names.sorted())")
        XCTAssertFalse(names.contains("Kettlebell Two Arm Military Press"), "\(names.sorted())")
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

    func testThePlanBuildersSingleEquipmentSelectionGetsTheBasics() {
        for (equipment, basics) in [(Equipment.barbell, PlanGenerator.barbellBasicNames),
                                    (.kettlebell, PlanGenerator.kettlebellBasicNames)] {
            let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
                goal: .strength, enduranceModality: nil, totalDaysPerWeek: 3, sessionDurationMinutes: 45,
                experience: .beginner, equipmentPreferences: [equipment])

            let week = week(PlanGeneratorInput(
                selections: selections, equipmentPreferences: [equipment], usesFixedWeekdays: false,
                trainingGoal: .strength))

            XCTAssertTrue(basics.isSubset(of: names(week)), "\(names(week).sorted())")
        }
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
        let allBasics = PlanGenerator.barbellBasicNames.union(PlanGenerator.kettlebellBasicNames)
        let pools: [Set<Equipment>] = [
            [.barbell, .bodyweight], [.barbell, .dumbbell], [.kettlebell, .bodyweight], [.kettlebell, .dumbbell],
            [.barbell, .kettlebell],
        ]
        for pool in pools {
            let kind: TrainingTypeKind = pool.contains(.barbell) ? .barbell : .kettlebell
            let mixed = week(input(bands: allVeryLow, equipment: pool, kind: kind))

            XCTAssertTrue(names(mixed).isDisjoint(with: allBasics), "\(pool): \(names(mixed).sorted())")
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

    func testTheBasicsAreOrdinaryExercisesOfTheirEquipment() throws {
        for (equipment, basics) in [(Equipment.barbell, PlanGenerator.barbellBasicNames),
                                    (.kettlebell, PlanGenerator.kettlebellBasicNames)] {
            for name in basics {
                let spec = try XCTUnwrap(ExerciseLibraryData.byName[name], name)
                XCTAssertEqual(spec.equipment, equipment, name)
                XCTAssertNotEqual(spec.difficultyLevel, .advanced, name)
                XCTAssertNil(spec.baselineMinBand, name)
            }
        }
    }
}
