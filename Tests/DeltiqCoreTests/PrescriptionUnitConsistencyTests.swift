import XCTest
@testable import DeltiqCore

/// Phase 5 (#312, "Einheit je Vorgabe"): Sekunden oder Wiederholungen haengen an der einzelnen
/// `ExerciseSpec` (Phase 4). Diese Tests beweisen, dass die Einheit auf jedem Core-Weg erhalten bleibt, auf
/// dem eine Vorgabe neu gebaut wird - Ersatzregeln, Uebungstausch, Tagesalternativen, Slot-Aufloesung der
/// Vorlagen, Entwurf. (Speichern, Neu rechnen, Anpassungs-Entwurf und Backup/Wiederherstellung prueft
/// `PrescriptionUnitLifecycleTests` in `DeltiqDataTests` gegen echte SwiftData-Container.)
final class PrescriptionUnitConsistencyTests: XCTestCase {

    private func plausible(_ spec: ExerciseSpec) -> Bool {
        spec.isTimeBased ? (spec.repsMin >= 10 && spec.repsMax <= 120) : spec.repsMax <= 30
    }

    // MARK: - Reviewte Ersatzregeln

    /// Jede Regel kopiert Saetze/Wdh./Pause der Quelle unveraendert auf das Ziel. Das ist nur dann
    /// einheitentreu, wenn Quelle und Ziel dieselbe Einheit haben - eine neue Regel zwischen Wdh.- und
    /// Zeit-Uebung faellt hier auf, bevor sie "12 Sekunden Ausfallschritte" erzeugt.
    func testReviewedSubstitutionRulesNeverCrossUnits() {
        let context = SubstitutionContext(goal: .hypertrophy, experienceTrack: .experienced)
        for rule in ReviewedSubstitutionCatalog.all {
            guard let source = ExerciseLibraryData.byName[rule.sourceExerciseName],
                  let target = ExerciseLibraryData.byName[rule.targetExerciseName] else {
                XCTFail("\(rule.id): Quelle oder Ziel fehlt im Katalog")
                continue
            }
            XCTAssertEqual(source.isTimeBased, target.isTimeBased, "\(rule.id): Quelle und Ziel brauchen dieselbe Einheit")
            XCTAssertFalse(source.isCardio || target.isCardio, "\(rule.id): Ersatzregeln gelten nur fuer Kraft-Uebungen")
            let original = ExerciseSpec(name: source.name, sets: 3, repsMin: 8, repsMax: 12, restSeconds: 90)
            guard let built = rule.buildPrescription(original, context) else { continue }
            XCTAssertEqual(built.name, target.name, "\(rule.id)")
            XCTAssertEqual(built.isTimeBased, target.isTimeBased, "\(rule.id): Einheit der gebauten Vorgabe")
            XCTAssertEqual([built.repsMin, built.repsMax], [8, 12], "\(rule.id): Dosis bleibt unveraendert")
        }
    }

    // MARK: - Uebungstausch (Builder-Entwurf, Baseline-Ersatz)

    func testExerciseSwapKeepsTheUnitOfTheTargetAndRedosesOnAChange() {
        let originals: [(label: String, spec: ExerciseSpec)] = [
            ("Bankdruecken (Wdh.)", ExerciseSpec(name: "Bankdrücken", sets: 4, repsMin: 6, repsMax: 8, restSeconds: 120, targetRir: 1.5)),
            ("Plank (Sek., Katalog)", ExerciseSpec(name: "Plank", sets: 3, repsMin: 30, repsMax: 45, restSeconds: 60)),
            ("Burpees (Wdh., explizit)", ExerciseSpec(name: "Burpees", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 60, isTimeBased: false)),
            ("Burpees (Sek., Katalog)", ExerciseSpec(name: "Burpees", sets: 3, repsMin: 30, repsMax: 45, restSeconds: 60)),
        ]
        let hold = PlanGenerator.holdSeconds(for: .intermediate)
        var failures: [String] = []
        var swaps = 0
        for (label, original) in originals {
            for target in ExerciseLibraryData.all where !target.isCardio && target.name != original.name {
                swaps += 1
                let adjusted = ExerciseAlternativeFinder.adjustedSpec(replacing: original, with: target, experience: .intermediate)
                if adjusted.isTimeBased != target.isTimeBased {
                    failures.append("\(label) -> \(target.name): Einheit \(adjusted.isTimeBased ? "Sek." : "Wdh.") statt Katalog-Einheit")
                }
                if adjusted.sets != original.sets || adjusted.restSeconds != original.restSeconds
                    || adjusted.targetRir != original.targetRir {
                    failures.append("\(label) -> \(target.name): Saetze/Pause/RIR nicht uebernommen")
                }
                let expected: [Int]
                if original.isTimeBased == target.isTimeBased {
                    expected = [original.repsMin, original.repsMax]
                } else {
                    expected = target.isTimeBased ? [hold.min, hold.max] : [8, 12]
                }
                if [adjusted.repsMin, adjusted.repsMax] != expected {
                    failures.append("\(label) -> \(target.name): \(adjusted.repsMin)-\(adjusted.repsMax) statt \(expected)")
                }
            }
        }
        print("[PrescriptionUnitConsistency] Uebungstausch: \(swaps) Tauschvorgaenge geprueft, Abweichungen: \(failures.count)")
        XCTAssertGreaterThan(swaps, originals.count * 200, "der Katalog muss tatsaechlich vollstaendig durchlaufen werden")
        XCTAssertTrue(failures.isEmpty, "Einheit/Dosis nach dem Tausch inkonsistent:\n" + failures.prefix(10).joined(separator: "\n"))
    }

    // MARK: - Tagesalternativen des Generators

    func testGeneratedDayAlternativesCarryTheCatalogUnitWithPlausibleDoses() {
        var failures: [String] = []
        var checkedDays = 0
        for kind in [TrainingTypeKind.bodyweight, .kettlebell, .dumbbell, .barbell] {
            for level in [DifficultyLevel.beginner, .advanced] {
                let input = PlanGeneratorInput(
                    selections: [PlanGeneratorTypeSelection(kind: kind, daysPerWeek: 4, sessionDurationMinutes: 45, experience: level)],
                    equipmentPreferences: [], usesFixedWeekdays: false
                )
                for day in PlanGenerator.generate(from: input).days.map(\.spec) {
                    guard case let .alternatives(alternatives) = PlanGenerator.targetedAlternatives(for: day, input: input, count: 3) else { continue }
                    for alternative in alternatives {
                        checkedDays += 1
                        for exercise in alternative.exercises where !exercise.isCardio {
                            let label = "\(kind)/\(level)/\(alternative.name)/\(exercise.name)"
                            if exercise.isTimeBased != (ExerciseLibraryData.byName[exercise.name]?.isTimeBased ?? false) {
                                failures.append("\(label): Einheit weicht vom Katalog ab")
                            }
                            if alternative.timeFormat == nil, exercise.role == .workingSet, !plausible(exercise) {
                                failures.append("\(label): \(exercise.repsMin)-\(exercise.repsMax) \(exercise.isTimeBased ? "Sek." : "Wdh.") unplausibel")
                            }
                        }
                    }
                }
            }
        }
        print("[PrescriptionUnitConsistency] Tagesalternativen: \(checkedDays) Alternativ-Tage geprueft, Abweichungen: \(failures.count)")
        XCTAssertGreaterThan(checkedDays, 10)
        XCTAssertTrue(failures.isEmpty, "Tagesalternativen mit falscher Einheit:\n" + failures.prefix(10).joined(separator: "\n"))
    }

    /// Kettlebell-EMOM: "12" sind Wiederholungen pro Minute. Im gemischten Pool (Kettlebell + Koerpergewicht
    /// + Kurzhantel) darf dort keine Zeit-Uebung stehen, sonst wuerde aus "Plank" oder "Farmer's Walk"
    /// "12 Sekunden".
    func testKettlebellEmomDaysNeverPrescribeATimedExerciseAsRepetitions() {
        var emomDays = 0
        let pools: [Set<Equipment>?] = [nil, [.kettlebell, .bodyweight], [.kettlebell, .dumbbell, .bodyweight]]
        for pool in pools {
            for level in [DifficultyLevel.beginner, .intermediate, .advanced] {
                let input = PlanGeneratorInput(
                    selections: [PlanGeneratorTypeSelection(
                        kind: .kettlebell, daysPerWeek: 4, sessionDurationMinutes: 30, experience: level, equipmentPool: pool
                    )],
                    equipmentPreferences: [], usesFixedWeekdays: false
                )
                for run in 0..<12 {
                    for day in PlanGenerator.generate(from: input, shuffle: run > 0).days.map(\.spec) where day.timeFormat == .emom {
                        emomDays += 1
                        for exercise in day.exercises {
                            XCTAssertFalse(exercise.isTimeBased, "EMOM '\(day.name)': \(exercise.name) ist zeitbasiert, steht aber mit \(exercise.repsMin) Wdh. da")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(emomDays, 0, "Das Szenario muss tatsaechlich EMOM-Tage erzeugen")
    }

    // MARK: - Slot-Aufloesung der Vorlagen

    private func template(authored: ExerciseSpec, slot: TemplateSlot) -> ProgramTemplate {
        ProgramTemplate(
            id: "synthetic_slot_unit", name: "Synthetisch", tagline: "t", descriptionText: "d", focus: "f",
            daysPerWeek: 1,
            days: [DaySpec(name: "Tag", type: .push, sequenceIndex: 1, exercises: [authored])],
            slots: [[slot]]
        )
    }

    private var nothingAvailable: UserEquipmentProfile {
        UserEquipmentProfile(availability: [
            .barbell: .unavailable, .rack: .unavailable, .flatBench: .unavailable, .adjustableBench: .unavailable,
            .dumbbell: .unavailable, .kettlebell: .unavailable, .pullUpBar: .unavailable,
            .cableStation: .unavailable, .machineStation: .unavailable
        ])
    }

    /// Eine im Template ausdruecklich als Wiederholungen geschriebene Vorgabe (Burpees 10-12 Wdh.) darf
    /// durch die Slot-Aufloesung nicht auf den Katalog-Standard "Sekunden" zurueckfallen.
    func testResolvedSlotsKeepTheAuthoredUnitOfTheDefault() throws {
        let authored = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 60, targetRir: 1.5, isTimeBased: false)
        let slot = TemplateSlot(defaultExerciseName: "Burpees", reviewedAlternatives: [], sets: 3, repsMin: 10, repsMax: 12, restSeconds: 60)
        let resolved = try XCTUnwrap(template(authored: authored, slot: slot).resolvedSlots(against: nothingAvailable))
        let spec = try XCTUnwrap(resolved.days.first?.exercises.first)
        XCTAssertEqual(spec.name, "Burpees")
        XCTAssertFalse(spec.isTimeBased, "10-12 Burpees sind Wiederholungen, nicht Sekunden")
        XCTAssertEqual([spec.repsMin, spec.repsMax], [10, 12])
        XCTAssertEqual(spec.targetRir, 1.5)
    }

    func testASlotAlternativeWithAnotherUnitIsReDosedInItsOwnUnit() throws {
        let authored = ExerciseSpec(name: "Bankdrücken", sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90, targetRir: 1.5)
        let slot = TemplateSlot(defaultExerciseName: "Bankdrücken", reviewedAlternatives: ["Plank"], sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90)
        let resolved = try XCTUnwrap(template(authored: authored, slot: slot).resolvedSlots(against: nothingAvailable))
        XCTAssertEqual(resolved.usedAlternatives.map(\.usedName), ["Plank"], "Vorbedingung: der Slot muss auf die Alternative fallen")
        let spec = try XCTUnwrap(resolved.days.first?.exercises.first)
        let hold = PlanGenerator.holdSeconds(for: .intermediate)
        XCTAssertEqual(spec.name, "Plank")
        XCTAssertTrue(spec.isTimeBased)
        XCTAssertEqual([spec.repsMin, spec.repsMax], [hold.min, hold.max], "8-10 Wiederholungen duerfen nicht als 8-10 Sekunden Halten stehen")
        XCTAssertEqual(spec.sets, 3)
        XCTAssertEqual(spec.restSeconds, 90)
        XCTAssertEqual(spec.targetRir, 1.5, "der Alternative bleibt die RIR der Vorlagen-Vorgabe")
    }

    /// Der echte Fall: hybrid_performance mit Kurzhanteln ersetzt "Wadenheben (stehend, LH)" (12-15 Wdh.)
    /// durch "Farmer's Walk" (zeitbasiert).
    func testHybridPerformanceDumbbellFarmersWalkIsAHoldDoseNotRepetitions() throws {
        let hybrid = try XCTUnwrap(ProgramTemplates.all.first { $0.id == "hybrid_performance" })
        let dumbbellOnly = UserEquipmentProfile(
            availability: [
                .dumbbell: .available, .flatBench: .available, .adjustableBench: .available,
                .barbell: .unavailable, .kettlebell: .unavailable, .rack: .unavailable,
                .pullUpBar: .unavailable, .cableStation: .unavailable, .machineStation: .unavailable
            ],
            counts: [.dumbbell: 2]
        )
        let resolved = try XCTUnwrap(hybrid.resolvedSlots(against: dumbbellOnly))
        let farmers = try XCTUnwrap(resolved.days.flatMap(\.exercises).first { $0.name == "Farmer's Walk" })
        XCTAssertTrue(farmers.isTimeBased)
        XCTAssertGreaterThanOrEqual(farmers.repsMin, 20, "ein Tragen von \(farmers.repsMin) Sekunden ist kein Trainingsreiz")
        XCTAssertLessThanOrEqual(farmers.repsMax, 120)
    }

    func testEverySlotResolutionIsDosedInItsOwnUnit() {
        let profiles: [(String, UserEquipmentProfile)] = [
            ("unbekannt", UserEquipmentProfile()),
            ("nichts", nothingAvailable),
            ("Kurzhanteln", UserEquipmentProfile(
                availability: [.dumbbell: .available, .flatBench: .available, .barbell: .unavailable, .kettlebell: .unavailable,
                               .rack: .unavailable, .pullUpBar: .unavailable, .cableStation: .unavailable, .machineStation: .unavailable],
                counts: [.dumbbell: 2])),
            ("Kettlebell", UserEquipmentProfile(
                availability: [.kettlebell: .available, .dumbbell: .unavailable, .barbell: .unavailable, .rack: .unavailable,
                               .flatBench: .unavailable, .pullUpBar: .unavailable, .cableStation: .unavailable, .machineStation: .unavailable])),
        ]
        var failures: [String] = []
        var resolvedSpecs = 0
        for template in ProgramTemplates.all where template.slots != nil {
            for (profileName, profile) in profiles {
                guard let resolved = template.resolvedSlots(against: profile) else { continue }
                for day in resolved.days {
                    for exercise in day.exercises where !exercise.isCardio && exercise.role == .workingSet && day.timeFormat == nil {
                        resolvedSpecs += 1
                        if !plausible(exercise) {
                            failures.append("\(template.id)/\(profileName)/\(day.name)/\(exercise.name): \(exercise.repsMin)-\(exercise.repsMax) \(exercise.isTimeBased ? "Sek." : "Wdh.")")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(resolvedSpecs, 50)
        XCTAssertTrue(failures.isEmpty, "Slot-Aufloesung mit falscher Einheit/Dosis:\n" + failures.joined(separator: "\n"))
    }

    // MARK: - Entwurf

    func testDraftOperationsKeepTheUnitOfEveryPrescription() throws {
        let burpeesReps = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 10, repsMax: 12, isTimeBased: false)
        let plank = ExerciseSpec(name: "Plank", sets: 3, repsMin: 30, repsMax: 45)
        let burpeesSeconds = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 30, repsMax: 45)
        var draft = PlanDraft(generated: [
            DaySpec(name: "A", type: .push, sequenceIndex: 1, exercises: [burpeesReps, plank]),
            DaySpec(name: "B", type: .pull, sequenceIndex: 2, exercises: [burpeesSeconds]),
            DaySpec(name: "C", type: .legs, sequenceIndex: 3, exercises: [ExerciseSpec(name: "Kniebeuge", sets: 3, repsMin: 8, repsMax: 10)])
        ])
        let dayA = draft.days[0].id
        let dayB = draft.days[1].id

        XCTAssertTrue(draft.moveDay(dayA, toIndex: 2))
        func resolved(_ name: String) throws -> DaySpec {
            try XCTUnwrap(draft.resolvedDaySpecs.first { $0.name == name }, "Tag \(name) fehlt")
        }
        XCTAssertEqual(try resolved("A").exercises, [burpeesReps, plank], "Verschieben darf die Vorgaben nicht veraendern")

        // Uebungstausch im Entwurf: Plank (Sek.) -> Crunches (Wdh.) uebernimmt den Wdh.-Bereich der
        // Wdh.-Geschwister - die explizit als Wiederholungen geschriebenen Burpees zaehlen dazu.
        let plankID = try XCTUnwrap(draft.days.first { $0.id == dayA }?.exercises.last?.id)
        let siblings = try resolved("A").exercises
        let crunches = try XCTUnwrap(ExerciseLibraryData.byName["Crunches (BW)"])
        let swapped = ExerciseAlternativeFinder.adjustedSpec(replacing: plank, with: crunches, alongside: siblings, experience: .intermediate)
        XCTAssertTrue(draft.replaceExercise(dayID: dayA, exerciseID: plankID, with: swapped))
        let exercisesA = try resolved("A").exercises
        XCTAssertEqual(exercisesA.first, burpeesReps)
        XCTAssertFalse(exercisesA[1].isTimeBased)
        XCTAssertEqual([exercisesA[1].repsMin, exercisesA[1].repsMax], [10, 12])

        // Tages-Alternative (replaceContent): der neue Inhalt kommt unveraendert an, der Rest bleibt.
        let alternative = DaySpec(name: "B2", type: .pull, sequenceIndex: 2, exercises: [plank, burpeesReps])
        XCTAssertTrue(draft.replaceContent(of: dayB, with: alternative))
        XCTAssertEqual(try resolved("B2").exercises, [plank, burpeesReps])
        XCTAssertTrue(try resolved("B2").exercises[0].isTimeBased)
        XCTAssertFalse(try resolved("B2").exercises[1].isTimeBased)
    }
}
