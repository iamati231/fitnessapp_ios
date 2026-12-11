import XCTest
@testable import DeltiqCore

final class ExerciseLibraryDataTests: XCTestCase {

    // MARK: Volume + uniqueness

    func testLibraryHasReasonableSize() {
        // Sanity guard against accidental truncation. Library should have at least
        // 70 entries to cover all major movement patterns + accessories.
        XCTAssertGreaterThanOrEqual(ExerciseLibraryData.all.count, 70,
                                    "Library shrunk below 70 entries — likely an accidental delete during refactor")
    }

    func testNamesAreUnique() {
        let names = ExerciseLibraryData.all.map(\.name)
        let unique = Set(names)
        if names.count != unique.count {
            // Surface the actual duplicates for debug ergonomics.
            let counts = Dictionary(grouping: names, by: { $0 }).mapValues { $0.count }
            let dupes = counts.filter { $0.value > 1 }.keys.sorted()
            XCTFail("duplicate exercise names in library: \(dupes)")
        }
    }

    func testNamesAreNonEmpty() {
        for spec in ExerciseLibraryData.all {
            XCTAssertFalse(spec.name.isEmpty, "empty exercise name in library")
            XCTAssertFalse(spec.name.trimmingCharacters(in: .whitespaces).isEmpty,
                           "whitespace-only exercise name in library")
        }
    }

    // MARK: System compounds

    /// Die kanonischen "Big Five" MUESSEN geflaggt bleiben — an ihnen haengt
    /// die Compound-Progression (`ProgramInstantiator` zieht daraus
    /// `Exercise.isCompound`, was die Steigerungs-Schrittweite bestimmt).
    ///
    /// DEL-230: Vorher verlangte dieser Test eine EXAKTE Liste von genau
    /// diesen fuenf. DEL-162 hat die Bibliothek um weitere Langhantel-
    /// Verbundlifts erweitert (Box Squat, Trap-Bar- und Deficit-Kreuzheben,
    /// Reissen, Umsetzen & Stossen) und sie korrekt mitgeflaggt — der Test
    /// schlug seitdem fehl, was nur niemand sah, weil `swift test` ab Mitte
    /// Mai nicht mehr lief (macOS-Build kaputt).
    ///
    /// Ein Exakt-Snapshot ist hier die falsche Zusicherung: er bricht bei
    /// jeder legitimen Bibliotheks-Erweiterung. Geprueft wird stattdessen die
    /// eigentliche Invariante — die Big Five sind dabei, und geflaggt wird nur,
    /// was auch wirklich ein Langhantel-Lift ist.
    func testCanonicalBigFiveAreFlaggedAsSystemCompound() {
        let compoundNames = Set(
            ExerciseLibraryData.all.filter(\.isSystemCompound).map(\.name)
        )
        let bigFive = [
            "Bankdrücken",
            "Kniebeuge",
            "Kreuzheben (konventionell)",
            "Rudern vorgebeugt",
            "Schulterdrücken (stehend)",
        ]
        for lift in bigFive {
            XCTAssertTrue(
                compoundNames.contains(lift),
                "\(lift) hat das isSystemCompound-Flag verloren — das aendert die Progressions-Schrittweite"
            )
        }
    }

    /// Gegenprobe: das Flag darf nicht auf Isolations- oder Maschinen-Uebungen
    /// wandern. Ein geflaggter Bizeps-Curl wuerde still eine Compound-
    /// Progression bekommen.
    func testSystemCompoundsAreBarbellLiftsOnly() {
        for spec in ExerciseLibraryData.all where spec.isSystemCompound {
            XCTAssertEqual(
                spec.equipment, .barbell,
                "\(spec.name) ist als System-Compound geflaggt, nutzt aber \(spec.equipment)"
            )
        }
    }

    // MARK: Time-based exercises

    func testTimeBasedFlagOnIsometrics() {
        // Plank, Wall Sit, Seitstütz are all isometric. These are also referenced
        // by the bodyweight programs — flag must be set for the auto-propagation
        // in `ProgramInstantiator` to work.
        let timeBased = Set(
            ExerciseLibraryData.all
                .filter { $0.isTimeBased }
                .map(\.name)
        )

        for required in ["Plank", "Seitstütz", "Mountain Climbers", "Burpees"] {
            XCTAssertTrue(timeBased.contains(required),
                          "Library spec '\(required)' should have isTimeBased = true")
        }
    }

    // MARK: minimumCount correctness

    /// Fuenf Uebungen, die auch mit einer einzelnen Kurzhantel ausgefuehrt
    /// werden koennen (alternierend), duerfen nicht minimumCount: 2 verlangen
    /// — sonst erscheint fuer Gym-Nutzer ohne eingegebene Stueckzahl
    /// faelschlich die orange Equipment-Warnung (DEL-Equipment-Count-Fix).
    func testSingleDumbbellExercisesRequireOnlyOneUnit() {
        // Profil: KH vorhanden, Stueckzahl unbekannt (nil), Bankvarianten vorhanden
        var profile = UserEquipmentProfile()
        profile.availability[.dumbbell] = .available
        profile.availability[.adjustableBench] = .available
        profile.availability[.flatBench] = .available
        // counts[.dumbbell] bewusst NICHT gesetzt → nil

        let names = [
            "Schulterdrücken (KH)",
            "Seitheben",
            "Bulgarische Kniebeuge (KH)",
            "Hammer Curl",
            "Schrägbank-Curl (KH)",
        ]
        for name in names {
            guard let spec = ExerciseLibraryData.byName[name],
                  let req = spec.equipmentRequirement else {
                XCTFail("'\(name)' fehlt im Katalog oder hat keine Anforderung"); continue
            }
            let result = req.evaluate(against: profile)
            XCTAssertTrue(result.isSatisfied,
                          "'\(name)' soll mit 1 KH erfuellt sein, aber evaluate gab \(result) zurueck")
        }
    }

    // MARK: Equipment coverage

    func testEveryEquipmentTypeHasAtLeastOneEntry() {
        // Drop in a new EnvironmentType later? This catches "we forgot to add a
        // single exercise for the new equipment slot" errors.
        for equipment in Equipment.allCases {
            let entries = ExerciseLibraryData.all.filter { $0.equipment == equipment }
            XCTAssertFalse(entries.isEmpty,
                           "Library has zero entries for equipment '\(equipment)'")
        }
    }

    func testEveryMuscleGroupHasAtLeastOneEntry() {
        for muscle in MuscleGroup.allCases {
            let entries = ExerciseLibraryData.all.filter { $0.primaryMuscle == muscle }
            XCTAssertFalse(entries.isEmpty,
                           "Library has zero entries for muscle '\(muscle)'")
        }
    }

    // MARK: Template-Catalog cross-reference

    /// Jeder Uebungsname in jedem ProgramTemplate muss in ExerciseLibraryData
    /// vorkommen. Unbekannte Namen lassen requiredEquipment und den Plan-
    /// Generator stumm fehlschlagen.
    func testAllTemplateExerciseNamesExistInLibrary() {
        let libraryNames = Set(ExerciseLibraryData.all.map(\.name))
        var missing: [String] = []
        for template in ProgramTemplates.all {
            // Haupttage
            for day in template.days {
                for exercise in day.exercises where !libraryNames.contains(exercise.name) {
                    missing.append("\(template.id)/\(exercise.name)")
                }
            }
            // Finding 4: equipmentVariants muessen ebenfalls abgedeckt sein
            for variant in template.equipmentVariants ?? [] {
                for day in variant.days {
                    for exercise in day.exercises where !libraryNames.contains(exercise.name) {
                        missing.append("\(template.id)/variant/\(exercise.name)")
                    }
                }
            }
            // Review PR #307 Runde 5, Punkt 4: Slot-Alternativen ebenfalls pruefen
            for slotDay in template.slots ?? [] {
                for slot in slotDay {
                    if !libraryNames.contains(slot.defaultExerciseName) {
                        missing.append("\(template.id)/slot-default/\(slot.defaultExerciseName)")
                    }
                    for alternative in slot.reviewedAlternatives where !libraryNames.contains(alternative) {
                        missing.append("\(template.id)/slot-alt/\(alternative)")
                    }
                }
            }
        }
        if !missing.isEmpty {
            XCTFail("Uebungsnamen nicht in ExerciseLibraryData: \(missing.sorted().joined(separator: ", "))")
        }
    }

    // MARK: Baseline band integrity (Modul-2-Audit, P2)

    /// `.unknown` ist nur als Nutzer-Zustand sinnvoll (Test uebersprungen) —
    /// als `baselineMinBand` wuerde es die Uebung fuer JEDEN Nutzer
    /// unerreichbar machen (siehe `BaselinePlanFilterTests.
    /// testUnknownAsRequiredBandIsUnreachableForEveryone`).
    func testNoCatalogEntryRequiresAnUnknownBaselineBand() {
        for spec in ExerciseLibraryData.all {
            XCTAssertNotEqual(spec.baselineMinBand, .unknown,
                              "'\(spec.name)' requires .unknown baseline band — unreachable for every user")
        }
    }

    // MARK: Category consistency (Modul Equipment-Substitution+Katalog)

    /// "Beinstrecker liegend"/"Beinstrecker" sind dieselbe physische Maschine
    /// (identische GIF-ID 0585) — muessen dieselbe Geraete-/Muskel-Klasse tragen.
    func testLyingLegExtensionMatchesMachineLegExtensionCategory() throws {
        let spec = try XCTUnwrap(ExerciseLibraryData.byName["Beinstrecker liegend"])
        XCTAssertEqual(spec.equipment, .machine)
        XCTAssertEqual(spec.primaryMuscle, .quads)
    }

    // MARK: Endurance sport kind

    /// "Gehen am Laufband (Steigung)" ist ein Laufband (Treadmill), derselbe
    /// Geraetetyp wie "Laufband"/"Gehen / Einlaufen" (beide .running) — fehlte
    /// bisher, obwohl kein mehrdeutiges Geraet wie Crosstrainer/Stepper.
    func testWalkingInclineTreadmillHasRunningSportKind() {
        guard let spec = ExerciseLibraryData.byName["Gehen am Laufband (Steigung)"] else {
            return XCTFail("'Gehen am Laufband (Steigung)' fehlt im Katalog")
        }
        XCTAssertEqual(spec.enduranceSportKind, .running)
    }

    // MARK: Phase 2 (Issue #308): neue EquipmentItem-Annotationen

    /// Schliesst 4 der 17 in PLAN_EQUIPMENT_MATCHING_AUDIT.md Abschnitt 13.1
    /// dokumentierten Annotations-Luecken. Jede Uebung zaehlte bislang als
    /// `notAnnotated` (`PlanEquipmentChecker` macht daraus `.unknown`, nie
    /// `.available`/`.unavailable`) — jetzt muss sie mit bestaetigt fehlendem
    /// Item unerfuellt und mit bestaetigt vorhandenem Item erfuellt sein.
    func testPhase2EquipmentAnnotationsCoverPreviouslyUnannotatedExercises() {
        let expectations: [(name: String, item: EquipmentItem)] = [
            ("T-Bar Rudern", .landmine),
            ("Trap-Bar-Kreuzheben", .trapBar),
            ("Battle Ropes", .battleRopes),
            ("Medizinball-Slam", .medicineBall),
        ]
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        for (name, item) in expectations {
            guard let spec = ExerciseLibraryData.byName[name], let requirement = spec.equipmentRequirement else {
                XCTFail("'\(name)' fehlt im Katalog oder hat keine Anforderung"); continue
            }
            XCTAssertFalse(requirement.evaluate(against: profile).isSatisfied,
                           "'\(name)' darf ohne bestaetigtes \(item) nicht erfuellt sein")
            profile.availability[item] = .available
            if name == "T-Bar Rudern" { profile.availability[.barbell] = .available }
            XCTAssertTrue(requirement.evaluate(against: profile).isSatisfied,
                          "'\(name)' muss mit bestaetigtem \(item) erfuellt sein")
            profile.availability[item] = .unavailable
            if name == "T-Bar Rudern" { profile.availability[.barbell] = .unavailable }
        }
    }

    /// Phase-2-Spezifikation (Issue #308), "fehlende/unannotierte
    /// EquipmentRequirements nicht stillschweigend als uneingeschraenkt
    /// verfuegbar behandeln": `PlanGenerator.strengthCandidates` schliesst eine
    /// Uebung OHNE `equipmentRequirement` jetzt aus, sobald ein Profil bekannt
    /// ist (statt sie blind durchzulassen) - das ist nur sicher, solange JEDER
    /// Katalog-Eintrag ein explizites `equipmentRequirement` traegt (auch wenn
    /// es nur `.all([])` ist, siehe z.B. "Rückenstrecken (Boden)"). Dieser Test
    /// haelt genau diese Invariante fest, damit ein kuenftig unannotierter
    /// Eintrag sofort hier auffaellt statt erst durch den stillen Ausschluss
    /// in `PlanGenerator` bemerkt zu werden.
    func testEveryLibraryEntryHasAnExplicitEquipmentRequirement() {
        let unannotated = ExerciseLibraryData.all.filter { $0.equipmentRequirement == nil }.map(\.name)
        XCTAssertTrue(unannotated.isEmpty,
                      "Uebungen ohne equipmentRequirement (werden von PlanGenerator ausgeschlossen, sobald ein Profil bekannt ist): \(unannotated)")
    }

    // MARK: Unabhaengiges Review PR #309 (Issue #308): fachlich falsche Annotationen korrigiert

    /// Ein Handgelenk-Roller braucht Stange, Seil UND Gewicht - `.all([])` (immer erfuellt) liess ihn in "Ohne Equipment"-
    /// Plaenen als einzige Bizeps-Uebung auftauchen.
    func testWristRollerRequiresAWeight() {
        guard let requirement = ExerciseLibraryData.byName["Handgelenk-Roller"]?.equipmentRequirement else {
            return XCTFail("'Handgelenk-Roller' fehlt im Katalog oder hat keine Anforderung")
        }
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        XCTAssertFalse(requirement.evaluate(against: profile).isSatisfied)
        profile.availability[.dumbbell] = .available
        XCTAssertTrue(requirement.evaluate(against: profile).isSatisfied)
    }

    /// Unterarm-Uebungen sind mangels `.forearms` als Bizeps katalogisiert; mit den Standard-Faktoren schlugen sie echte
    /// Curls in jedem Ziel (871 von 2059 Generator-Plaenen enthielten ein "Handgelenk-*").
    func testForearmExercisesNeverOutrankTheMatchingRealCurl() {
        let pairs: [(forearm: String, curl: String)] = [
            ("Handgelenk-Curl", "Bizeps-Curl (KH)"),
            ("Handgelenk-Curl (umgekehrt)", "Hammer Curl"),
            ("Handgelenk-Curl einarmig (KH)", "Bizeps-Curl (KH)"),
            ("Handgelenk-Curl (LH)", "Bizeps-Curl (LH)"),
            ("Handgelenk-Curl (Kabel)", "Kabel Curl"),
        ]
        for pair in pairs {
            guard let forearm = ExerciseLibraryData.byName[pair.forearm], let curl = ExerciseLibraryData.byName[pair.curl] else {
                XCTFail("\(pair) fehlt im Katalog"); continue
            }
            for goal in TrainingGoal.allCases {
                for experience in DifficultyLevel.allCases {
                    let forearmScore = PlanGenerator.exerciseScore(forearm, goal: goal, experience: experience, cnsLoadToday: 0, weeklyNames: [])
                    let curlScore = PlanGenerator.exerciseScore(curl, goal: goal, experience: experience, cnsLoadToday: 0, weeklyNames: [])
                    XCTAssertLessThan(forearmScore, curlScore, "\(pair.forearm) vs \(pair.curl) / \(goal) / \(experience)")
                }
            }
        }
    }

    /// Inverted Row brauchte eine NIEDRIGE, verstellbare Stange (siehe
    /// exercise_instructions.json) — `.all([])` (immer erfuellt) war schlicht
    /// falsch, UND eine gewoehnliche hoch montierte Klimmzugstange ist dafuer
    /// kein geeigneter Ersatz (Review-Vorgabe woertlich).
    func testInvertedRowRequiresRackNotJustAnyEquipment() {
        guard let requirement = ExerciseLibraryData.byName["Inverted Row"]?.equipmentRequirement else {
            return XCTFail("'Inverted Row' fehlt im Katalog oder hat keine Anforderung")
        }
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        XCTAssertFalse(requirement.evaluate(against: profile).isSatisfied)
        profile.availability[.pullUpBar] = .available
        XCTAssertFalse(requirement.evaluate(against: profile).isSatisfied,
                       "Eine gewoehnliche Klimmzugstange ist kein Ersatz fuer eine niedrige, verstellbare Stange")
        profile.availability[.rack] = .available
        XCTAssertTrue(requirement.evaluate(against: profile).isSatisfied)
    }

    /// Die vier "Alternating"-Kettlebell-Uebungen verlangen laut eigener
    /// Anleitung ausdruecklich "a kettlebell in each hand" — eine einzelne
    /// Kettlebell darf nicht genuegen.
    func testKettlebellAlternatingExercisesRequireTwoKettlebells() {
        let names = [
            "Kettlebell Alternating Hang Clean", "Kettlebell Alternating Press",
            "Kettlebell Alternating Press Liegend", "Kettlebell Alternating Row",
        ]
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        for name in names {
            guard let requirement = ExerciseLibraryData.byName[name]?.equipmentRequirement else {
                XCTFail("'\(name)' fehlt im Katalog oder hat keine Anforderung"); continue
            }
            profile.availability[.kettlebell] = .available
            profile.counts[.kettlebell] = 1
            XCTAssertFalse(requirement.evaluate(against: profile).isSatisfied,
                           "'\(name)' darf mit nur EINER Kettlebell nicht erfuellt sein")
            profile.counts[.kettlebell] = 2
            XCTAssertTrue(requirement.evaluate(against: profile).isSatisfied,
                          "'\(name)' muss mit zwei Kettlebells erfuellt sein")
        }
        profile.availability[.kettlebell] = .unavailable
        profile.counts[.kettlebell] = nil
    }

    /// Zubehoer/Befestigungspunkte (Review-Vorgabe): eine Kabelstation bringt
    /// nicht automatisch eine Fussschlaufe mit, ein Band nicht automatisch
    /// einen passenden Befestigungspunkt — beide muessen zusaetzlich zum
    /// Basis-Equipment bestaetigt sein.
    func testCableAndBandAccessoryRequirementsNeedBothBaseItemAndAccessory() {
        let ankleStrapExercises = ["Kabel Beinbeuge stehend", "Kabel Reverse Crunch"]
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        for name in ankleStrapExercises {
            guard let requirement = ExerciseLibraryData.byName[name]?.equipmentRequirement else {
                XCTFail("'\(name)' fehlt im Katalog oder hat keine Anforderung"); continue
            }
            profile.availability[.cableStation] = .available
            XCTAssertFalse(requirement.evaluate(against: profile).isSatisfied,
                           "'\(name)' darf ohne Fussschlaufe nicht erfuellt sein, auch mit Kabelstation")
            profile.availability[.ankleStrap] = .available
            XCTAssertTrue(requirement.evaluate(against: profile).isSatisfied)
            profile.availability[.cableStation] = .unavailable
            profile.availability[.ankleStrap] = .unavailable
        }

        let anchorPointExercises = [
            "Band Chest Press stehend", "Band Trizepsdrücken", "Band Kickback",
            "Band Beinbeuge liegend", "Band Pull-Through",
            // Issue #314 (PR-#316-Review): Nachfolger von "Band Chest Press stehend",
            // identische Anchor-Point-Anforderung (explizite Anleitung "attach to anchor point").
            // "Band Trizeps-Seitstreckung" (Nachfolger von "Band Trizepsdrücken") steht bewusst NICHT
            // hier -- laut Originalanleitung kein Befestigungspunkt noetig, siehe ExerciseLibraryData.
            "Band Chest Press einarmig",
        ]
        for name in anchorPointExercises {
            guard let requirement = ExerciseLibraryData.byName[name]?.equipmentRequirement else {
                XCTFail("'\(name)' fehlt im Katalog oder hat keine Anforderung"); continue
            }
            profile.availability[.resistanceBand] = .available
            XCTAssertFalse(requirement.evaluate(against: profile).isSatisfied,
                           "'\(name)' darf ohne Befestigungspunkt nicht erfuellt sein, auch mit Band")
            profile.availability[.anchorPoint] = .available
            XCTAssertTrue(requirement.evaluate(against: profile).isSatisfied)
            profile.availability[.resistanceBand] = .unavailable
            profile.availability[.anchorPoint] = .unavailable
        }
    }
}
