import XCTest
@testable import DeltiqCore

final class ProgramTemplatesTests: XCTestCase {

    // MARK: Inventory + uniqueness

    func testTwentyProgramsAreShipped() {
        // README 2.9: 14 → 19 Programme (CrossFit Bodyweight Rx/Scaled,
        // CrossFit mit Gewichten, Kettlebell Beginner/Advanced dazu).
        // Nutzer-Upload (13. August, zweite Runde): 19 → 20 (Kettlebell
        // Komplexe, neues .circuit-Zeitformat).
        // Phase 2 Catalog-Overhaul: 20 → 21 (full_body_3x_experienced).
        // Issue #51: 21 → 23 (push_pull_legs_7x, full_body_1x).
        // Phase 1 Smart-Onboarding: 23 → 28 (full_body_2x, home_gym_1x,
        // home_gym_2x, bodyweight_2x, bodyweight_1x — schliesst alle
        // 1-/2-Tage-Luecken fuer Gym, Home-Gym und Bodyweight).
        XCTAssertEqual(ProgramTemplates.all.count, 28,
                       "Editing the catalog needs an explicit count update — fail-fast prevents silent template drops")
    }

    func testProgramIDsAreUnique() {
        let ids = ProgramTemplates.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "duplicate program id detected")
    }

    func testProgramNamesAreUnique() {
        let names = ProgramTemplates.all.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "duplicate program name detected")
    }

    // MARK: Day-spec sanity (DEL-088 Rolling-Days)

    func testEveryProgramHasAtLeastOneTrainingDay() {
        for template in ProgramTemplates.all {
            XCTAssertFalse(template.days.isEmpty,
                           "\(template.name) hat keinen einzigen Trainingstag")
        }
    }

    /// DEL-088: Statt weekday haben Tage jetzt sequenceIndex (1-basiert,
    /// laufend 1...daysPerWeek). Keine Rest-Days mehr in Templates.
    func testSequenceIndexIsContinuousFromOne() {
        for template in ProgramTemplates.all {
            let indices = template.days.map(\.sequenceIndex).sorted()
            let expected = Array(1...template.daysPerWeek)
            XCTAssertEqual(indices, expected,
                           "\(template.name): sequenceIndex muss kontinuierlich 1...\(template.daysPerWeek) sein, ist \(indices)")
        }
    }

    func testNoTrainingDayHasDuplicateSequenceIndex() {
        for template in ProgramTemplates.all {
            let indices = template.days.map(\.sequenceIndex)
            XCTAssertEqual(indices.count, Set(indices).count,
                           "\(template.name) hat zwei Tage mit demselben sequenceIndex")
        }
    }

    /// DEL-088: Es darf KEINE Rest-Days mehr in den Templates geben.
    /// Der ProgramInstantiator fuellt die nicht-angekreuzten Wochentage
    /// automatisch mit `.rest` auf.
    func testNoRestDaysInTemplates() {
        for template in ProgramTemplates.all {
            let restDays = template.days.filter { $0.type == .rest }
            XCTAssertTrue(restDays.isEmpty,
                          "\(template.name) hat noch Rest-Day(s) in den Seed-Daten — Rolling-Days entfernt sie alle")
        }
    }

    // MARK: Exercise-spec sanity

    func testExerciseRepRangesAreValid() {
        for template in ProgramTemplates.all {
            for day in template.days {
                for exercise in day.exercises {
                    XCTAssertGreaterThan(exercise.sets, 0,
                                         "\(template.name) / \(day.name) / \(exercise.name): zero sets")
                    XCTAssertGreaterThan(exercise.repsMin, 0,
                                         "\(template.name) / \(day.name) / \(exercise.name): non-positive repsMin")
                    XCTAssertGreaterThanOrEqual(exercise.repsMax, exercise.repsMin,
                                                "\(template.name) / \(day.name) / \(exercise.name): repsMax (\(exercise.repsMax)) < repsMin (\(exercise.repsMin))")
                    XCTAssertGreaterThanOrEqual(exercise.restSeconds, 0,
                                                "\(template.name) / \(day.name) / \(exercise.name): negative restSeconds")
                }
            }
        }
    }

    func testDaysPerWeekFieldMatchesActualTrainingDays() {
        // The promised count in the picker UI must match what the user actually
        // ends up with after instantiation.
        // DEL-088: Templates enthalten jetzt NUR Trainings-Tage — die Anzahl
        // muss exakt `daysPerWeek` entsprechen.
        for template in ProgramTemplates.all {
            XCTAssertEqual(template.days.count, template.daysPerWeek,
                           "\(template.name) advertises \(template.daysPerWeek) days/week but has \(template.days.count) training days")
        }
    }

    // MARK: Environment targeting

    func testHomeGymProgramHasOnlyDumbbellExercises() {
        let homeGym = ProgramTemplates.all.first { $0.id == "home_gym_hero" }
        XCTAssertNotNil(homeGym, "home_gym_hero template not found")

        guard let homeGym else { return }
        XCTAssertEqual(homeGym.targetEnvironment, .homeGym)

        let allowedNames = Set(
            ExerciseLibraryData.all
                .filter { [.dumbbell, .bodyweight, .band].contains($0.equipment) }
                .map(\.name)
        )
        for day in homeGym.days {
            for exercise in day.exercises {
                XCTAssertTrue(allowedNames.contains(exercise.name),
                              "home_gym_hero references '\(exercise.name)' which isn't in the dumbbell/bodyweight/band library subset")
            }
        }
    }

    func testBodyweightProgramHasOnlyBodyweightExercises() {
        let bw = ProgramTemplates.all.first { $0.id == "bodyweight_mastery" }
        XCTAssertNotNil(bw)

        guard let bw else { return }
        XCTAssertEqual(bw.targetEnvironment, .noEquipment)

        let allowedNames = Set(
            ExerciseLibraryData.all
                .filter { [.bodyweight, .band].contains($0.equipment) }
                .map(\.name)
        )
        for day in bw.days {
            for exercise in day.exercises {
                XCTAssertTrue(allowedNames.contains(exercise.name),
                              "bodyweight_mastery references '\(exercise.name)' which isn't in the bodyweight/band library subset")
            }
        }
    }

    // MARK: Cardio + Time-based propagation

    func testCardioFlagOnlySetForKnownCardioFinishers() {
        let allowedCardioCarriers: Set<String> = [
            "fat_loss_fullbody",
            "hybrid_beginner",
            "hybrid_balanced",
            "hybrid_performance"
        ]
        for template in ProgramTemplates.all where !allowedCardioCarriers.contains(template.id) {
            let cardioExercises = template.days.flatMap { $0.exercises }.filter { $0.isCardio }
            XCTAssertTrue(cardioExercises.isEmpty,
                          "\(template.name) has unexpected cardio-flagged exercises: \(cardioExercises.map(\.name))")
        }
    }

    // MARK: README 2.9 Zeitformate (AMRAP/EMOM/Auf Zeit)

    /// AMRAP/EMOM brauchen einen Deckel, sonst weiss der Player nicht, wann
    /// die Runde/Minute endet (die View-Defaults von 12/20 Minuten sind nur
    /// ein Nothelfer fuer fehlerhafte Daten, kein Ersatz fuer echte Werte
    /// in den Templates selbst).
    func testAmrapAndEmomDaysHaveATimeCap() {
        for template in ProgramTemplates.all {
            for day in template.days {
                guard let format = day.timeFormat, format == .amrap || format == .emom else { continue }
                XCTAssertNotNil(day.timeCapMinutes,
                                "\(template.name) / \(day.name): \(format) ohne timeCapMinutes")
                XCTAssertGreaterThan(day.timeCapMinutes ?? 0, 0,
                                     "\(template.name) / \(day.name): timeCapMinutes muss positiv sein")
            }
        }
    }

    /// Nutzer-Feedback (13. August, zweite Runde): `.circuit`-Tage brauchen
    /// alle drei Zirkel-Felder, sonst faellt der Player auf die generischen
    /// `defaultCircuitRounds()`/`defaultCircuitRestSeconds()`-Fallbacks
    /// zurueck statt die im Template beabsichtigten Werte zu zeigen -
    /// gleiches Fail-fast-Prinzip wie `testAmrapAndEmomDaysHaveATimeCap`.
    func testCircuitDaysHaveCompleteConfiguration() {
        for template in ProgramTemplates.all {
            for day in template.days where day.timeFormat == .circuit {
                XCTAssertNotNil(day.circuitRounds,
                                "\(template.name) / \(day.name): .circuit ohne circuitRounds")
                XCTAssertGreaterThan(day.circuitRounds ?? 0, 0,
                                     "\(template.name) / \(day.name): circuitRounds muss positiv sein")
                XCTAssertNotNil(day.circuitRestSeconds,
                                "\(template.name) / \(day.name): .circuit ohne circuitRestSeconds")
                XCTAssertGreaterThan(day.circuitRestSeconds ?? 0, 0,
                                     "\(template.name) / \(day.name): circuitRestSeconds muss positiv sein")
                XCTAssertNotNil(day.circuitMode,
                                "\(template.name) / \(day.name): .circuit ohne circuitMode")
            }
        }
    }

    /// Ergaenzt `testExerciseRepRangesAreValid`: bei `.circuit` spiegelt
    /// `ExerciseSpec.sets` bewusst `circuitRounds` (gleiche Konvention wie
    /// bei Auf-Zeit) - eine Abweichung waere ein stiller Kopier-Fehler beim
    /// Anlegen des Tages, keine gueltige Variation.
    func testCircuitExerciseSetsMatchCircuitRounds() {
        for template in ProgramTemplates.all {
            for day in template.days where day.timeFormat == .circuit {
                for exercise in day.exercises {
                    XCTAssertEqual(exercise.sets, day.circuitRounds,
                                   "\(template.name) / \(day.name) / \(exercise.name): sets (\(exercise.sets)) != circuitRounds (\(day.circuitRounds ?? -1))")
                }
            }
        }
    }

    /// Zeitformat-Tage tragen kein Ad-Hoc-/Zusatz-Feld, das sie versehentlich
    /// wie einen normalen Kraft-Tag behandeln liesse — DayType.rest ist fuer
    /// Zeitformat-Tage genauso ausgeschlossen wie fuer normale Tage.
    func testTimedFormatDaysAreNeverRestDays() {
        for template in ProgramTemplates.all {
            for day in template.days where day.timeFormat != nil {
                XCTAssertNotEqual(day.type, .rest,
                                  "\(template.name) / \(day.name) ist ein Zeitformat-Tag mit type .rest")
            }
        }
    }

    // MARK: DEL-090 Quiz-Tags

    /// Jeder Plan muss mindestens ein Experience-Level UND ein Goal als Tag
    /// tragen — sonst kann der `PlanMatchmaker` ihn nicht ranken.
    func testEveryTemplateHasOnboardingTags() {
        for template in ProgramTemplates.all {
            XCTAssertFalse(template.targetExperience.isEmpty,
                           "\(template.name) hat keine targetExperience-Tags")
            XCTAssertFalse(template.targetGoals.isEmpty,
                           "\(template.name) hat keine targetGoals-Tags")
        }
    }

    /// Umgekehrte Richtung zu `testEveryTemplateHasOnboardingTags`: jedes
    /// waehlbare `TrainingGoal` muss von mindestens einem Template abgedeckt
    /// sein, sonst gibt es eine "tote" Quiz-Auswahl, die nie einen Ziel-
    /// Matchbonus bekommen kann (siehe die `.fatloss`/`.weightLoss`-
    /// Doppelsemantik, die genau das verursacht hatte).
    func testEveryTrainingGoalHasAtLeastOneTemplate() {
        for goal in TrainingGoal.allCases {
            let hasTemplate = ProgramTemplates.all.contains { $0.targetGoals.contains(goal) }
            XCTAssertTrue(hasTemplate, "TrainingGoal.\(goal) hat kein einziges Template — tote Quiz-Auswahl")
        }
    }

    // MARK: Phase 3 Catalog-Overhaul: Library-Validation

    /// Jeder Übungsname in einem Template muss in der ExerciseLibraryData
    /// vorhanden sein — sonst bricht die Übungsdetail-Ansicht lautlos.
    func testAllExerciseNamesExistInLibrary() {
        let libraryNames = Set(ExerciseLibraryData.all.map(\.name))
        for template in ProgramTemplates.all {
            for day in template.days {
                for exercise in day.exercises {
                    XCTAssertTrue(libraryNames.contains(exercise.name),
                                  "\(template.name) / \(day.name): '\(exercise.name)' nicht in ExerciseLibraryData")
                }
            }
            // Finding 4: equipmentVariants-Tage ebenfalls pruefen
            for variant in template.equipmentVariants ?? [] {
                for day in variant.days {
                    for exercise in day.exercises {
                        XCTAssertTrue(libraryNames.contains(exercise.name),
                                      "\(template.name) / Variant / \(day.name): '\(exercise.name)' nicht in ExerciseLibraryData")
                    }
                }
            }
            // Review PR #307 Runde 5, Punkt 4: Slot-Alternativen
            // (TemplateSlot.defaultExerciseName/reviewedAlternatives)
            // ebenfalls gegen die Bibliothek pruefen — bisher komplett
            // ungeprueft, ein Tippfehler haette TemplateSlotResolver
            // lautlos auf den Default zurueckfallen lassen.
            for slotDay in template.slots ?? [] {
                for slot in slotDay {
                    XCTAssertTrue(libraryNames.contains(slot.defaultExerciseName),
                                  "\(template.name) / Slot: Default '\(slot.defaultExerciseName)' nicht in ExerciseLibraryData")
                    for alternative in slot.reviewedAlternatives {
                        XCTAssertTrue(libraryNames.contains(alternative),
                                      "\(template.name) / Slot: Alternative '\(alternative)' nicht in ExerciseLibraryData")
                    }
                }
            }
        }
    }

    /// P1-Review (Issue #314): Templates referenzieren feste Uebungsnamen ohne
    /// jeden Laufzeit-Gate-Aufruf (`ProgramInstantiator.instantiate` mappt sie
    /// 1:1 in den Plan, siehe `libraryLookupSpecs` -- reine Metadaten-Anreicherung,
    /// kein Filter). Ohne diesen Coverage-Test koennte eine deaktivierte Uebung
    /// als Default, Variant-Tag ODER (ausserhalb von `TemplateSlotResolver`, der
    /// das bereits separat prueft) als Slot-Kandidat unbemerkt in einem neu
    /// adoptierten Plan landen.
    func testNoTemplateReferencesAnExerciseIneligibleInTheLibrary() {
        let specByName = Dictionary(uniqueKeysWithValues: ExerciseLibraryData.all.map { ($0.name, $0) })
        func assertEligible(_ name: String, _ context: String) {
            guard let spec = specByName[name] else { return } // bereits von testAllExerciseNamesExistInLibrary abgedeckt
            XCTAssertTrue(ExerciseEligibilityGate.isEligible(spec, equipmentProfile: nil, allowedDifficulties: nil),
                          "\(context): '\(name)' ist im Gate nicht eligible (z. B. deaktiviert)")
        }
        for template in ProgramTemplates.all {
            for day in template.days {
                for exercise in day.exercises {
                    assertEligible(exercise.name, "\(template.name) / \(day.name)")
                }
            }
            for variant in template.equipmentVariants ?? [] {
                for day in variant.days {
                    for exercise in day.exercises {
                        assertEligible(exercise.name, "\(template.name) / Variant / \(day.name)")
                    }
                }
            }
            for slotDay in template.slots ?? [] {
                for slot in slotDay {
                    assertEligible(slot.defaultExerciseName, "\(template.name) / Slot-Default")
                    for alternative in slot.reviewedAlternatives {
                        assertEligible(alternative, "\(template.name) / Slot-Alternative")
                    }
                }
            }
        }
    }

    /// P5.3: `ExerciseRole.cooldown` existierte vorher nur im Datenmodell und
    /// in der UI-Anzeige (`ExerciseCard`), wurde aber von KEINEM Generator-
    /// oder Template-Pfad je tatsaechlich erzeugt. Regressionstest gegen ein
    /// erneutes Leerlaufen dieser Rolle.
    func testAtLeastOneTemplateExerciseHasCooldownRole() {
        let hasCooldownExercise = ProgramTemplates.all.contains { template in
            template.days.contains { day in
                day.exercises.contains { $0.role == .cooldown }
            }
        }
        XCTAssertTrue(hasCooldownExercise, "Kein einziges Template erzeugt je eine Uebung mit role == .cooldown")
    }

    /// Audit-Fund (Modul Equipment-Substitution+Katalog): `bodyweightMastery`s
    /// Tag "Pull & Beine" listete "Ausfallschritte (BW)" zweimal mit
    /// UNTERSCHIEDLICHEN Saetzen/Wdh. (Copy-Paste-Rest) — anders als die
    /// etablierten, bewussten Links/Rechts-Duplikate (z.B. "Kettlebell Snatch"
    /// bei kettlebellAdvanced), die immer identische Werte tragen. Ein
    /// doppelter Name mit abweichenden Werten ist in keinem Tag plausibel und
    /// wird hier app-weit ausgeschlossen.
    func testNoExerciseNameRepeatsWithDifferingVolumeInTheSameDay() {
        for template in ProgramTemplates.all {
            for day in template.days {
                var seen: [String: ExerciseSpec] = [:]
                for exercise in day.exercises {
                    if let first = seen[exercise.name] {
                        let firstVolume = "\(first.sets)|\(first.repsMin)|\(first.repsMax)|\(first.restSeconds)"
                        let currentVolume = "\(exercise.sets)|\(exercise.repsMin)|\(exercise.repsMax)|\(exercise.restSeconds)"
                        XCTAssertEqual(
                            firstVolume, currentVolume,
                            "\(template.name) / \(day.name): '\(exercise.name)' kommt zweimal mit unterschiedlichen Saetzen/Wdh./Pause vor"
                        )
                    }
                    seen[exercise.name] = exercise
                }
            }
        }
    }
}
