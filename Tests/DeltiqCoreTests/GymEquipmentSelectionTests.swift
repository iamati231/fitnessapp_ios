import XCTest
@testable import DeltiqCore

/// P1 Planwahl: geraete- und erfahrungsgerechte Uebungsauswahl fuer Gym-Plaene. Deckt die Regressionsmatrix des Tickets:
/// Einsteiger-Reihenfolge Maschine/Kabel > Kurzhantel > Langhantel (nur Ranking), Behelfsuebungen nur als letzte
/// Ausweichmoeglichkeit, Kettlebell/Widerstandsband nie Teil der unbelegten Gym-Annahme (ausdrueckliche Wahl zaehlt,
/// ausdrueckliche Ausschluesse gewinnen), kein kuenstlicher Vielfaltsbonus, Heim-Training unveraendert.
///
/// Die Plan-Tests laufen ueber ein Raster aus Ziel x Tageszahl x Erfahrung und sammeln ALLE Abweichungen in EINER
/// Fehlermeldung (plus ausgegebene Beispielplaene), damit ein einziger CI-Lauf das ganze Bild zeigt.
final class GymEquipmentSelectionTests: XCTestCase {

    private static let goals: [TrainingGoal] = [.hypertrophy, .strength, .hybrid, .weightLoss, .functional]
    private static let levels: [DifficultyLevel] = [.beginner, .intermediate, .advanced]
    /// Befunde des Plan-Analysators, die "Plan unvollstaendig/leer" bedeuten (nicht: Zeit- oder Poolgrenzen).
    private static let structuralIssueCodes: Set<String> = [
        "emptyPlan", "emptyDay", "emptyPool", "missingMuscle", "missingPattern", "notInPool", "duplicateInDay"
    ]
    private static let towelRow = "Handtuch-Rudern (Türrahmen)"

    // MARK: - Helfer

    /// Die Gym-Annahme genau so, wie Plan-Assistent und Onboarding sie bekommen (Gym, keine eigenen Angaben).
    private func gymAssumption(excluding excluded: [EquipmentItem] = []) -> UserEquipmentProfile {
        var individual = UserEquipmentProfile()
        for item in excluded { individual.availability[item] = .unavailable }
        return EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: individual, confirmedComplete: false
        ).effectiveProfile
    }

    private func synthetic(_ name: String, _ equipment: Equipment, improvised: Bool = false) -> ExerciseTemplateSpec {
        ExerciseTemplateSpec(
            name: name, equipment: equipment, primaryMuscle: .back, difficultyLevel: .beginner, isImprovised: improvised
        )
    }

    private func score(_ spec: ExerciseTemplateSpec, _ level: DifficultyLevel, goal: TrainingGoal = .hypertrophy) -> Double {
        PlanGenerator.exerciseScore(spec, goal: goal, experience: level, cnsLoadToday: 0, weeklyNames: [])
    }

    private func built(
        goal: TrainingGoal, days: Int, level: DifficultyLevel, preferences: Set<Equipment>, profile: UserEquipmentProfile?
    ) -> (result: PlanGenerator.Result, input: PlanGeneratorInput)? {
        let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
            goal: goal, enduranceModality: nil, totalDaysPerWeek: days, sessionDurationMinutes: 45,
            experience: level, equipmentPreferences: preferences
        ).filter { !$0.kind.isCardio }
        guard !selections.isEmpty else { return nil }
        let input = PlanGeneratorInput(
            selections: selections, equipmentPreferences: preferences, usesFixedWeekdays: false,
            trainingGoal: goal, equipmentProfile: profile
        )
        return (PlanGenerator.generate(from: input), input)
    }

    private func equipment(of exercise: ExerciseSpec) -> Equipment? {
        ExerciseLibraryData.byName[exercise.name]?.equipment
    }

    /// Die Uebung braucht ein Geraet, das das Profil nicht hergibt (z.B. die Kettlebell selbst, nicht nur eine
    /// Kurzhantel-Alternative aus `.any`).
    private func needsAccessory(_ spec: ExerciseTemplateSpec, _ profile: UserEquipmentProfile) -> Bool {
        guard let requirement = spec.equipmentRequirement else { return false }
        return !requirement.evaluate(against: profile).isSatisfied
    }

    private func describe(_ result: PlanGenerator.Result) -> String {
        result.days.map { day in
            let items = day.spec.exercises.map { "\($0.name) [\(equipment(of: $0)?.rawValue ?? "?")]" }
            return "    \(day.spec.name): " + items.joined(separator: ", ")
        }.joined(separator: "\n")
    }

    // MARK: - Ranking: Einsteiger (Matrix 1, 2, 3, 10)

    func testBeginnerRanksMachineAndCableBeforeDumbbellBeforeBarbell() {
        for goal in Self.goals {
            let machine = score(synthetic("Syn Maschine", .machine), .beginner, goal: goal)
            let cable = score(synthetic("Syn Kabel", .cable), .beginner, goal: goal)
            let dumbbell = score(synthetic("Syn Kurzhantel", .dumbbell), .beginner, goal: goal)
            let barbell = score(synthetic("Syn Langhantel", .barbell), .beginner, goal: goal)
            XCTAssertEqual(machine, cable, accuracy: 1e-9, "\(goal): Maschine und Kabel stehen gleichauf")
            XCTAssertGreaterThan(cable, dumbbell, "\(goal): Maschine/Kabel vor Kurzhantel")
            XCTAssertGreaterThan(dumbbell, barbell, "\(goal): Kurzhantel vor Langhantel")
        }
    }

    /// Nur ein Ranking: eine deutlich besser zum Ziel passende Langhantel-Uebung gewinnt weiter gegen eine
    /// durchschnittliche Maschinen-Uebung - die Einsteiger-Praeferenz schliesst nichts aus.
    func testBeginnerPreferenceIsARankingNotAnExclusion() {
        let heavyBarbell = ExerciseTemplateSpec(
            name: "Syn Langhantel schwer", equipment: .barbell, primaryMuscle: .quads, difficultyLevel: .beginner,
            isSystemCompound: true, cnsDemandFactor: 0.5, axialLoadFactor: 0.9
        )
        let machine = synthetic("Syn Maschine", .machine)
        XCTAssertGreaterThan(
            score(heavyBarbell, .beginner, goal: .strength), score(machine, .beginner, goal: .strength),
            "deutlich bessere Zielpassung schlaegt die Einsteiger-Praeferenz"
        )
    }

    /// Fortgeschrittene und Geuebte bekommen KEINE pauschale Geraete-Praeferenz (und keinen Vielfaltsbonus mehr).
    func testIntermediateAndAdvancedGetNoBlanketEquipmentPreference() {
        for level in [DifficultyLevel.intermediate, .advanced] {
            let scores = [Equipment.machine, .cable, .dumbbell, .barbell, .bodyweight, .kettlebell, .band]
                .map { score(synthetic("Syn \($0.rawValue)", $0), level) }
            XCTAssertLessThan((scores.max() ?? 0) - (scores.min() ?? 0), 1e-9, "\(level): alle Geraete gleich bewertet: \(scores)")
        }
    }

    // MARK: - Behelfsuebungen (Matrix 4, 5)

    func testCatalogFlagsTheTowelRowAndNoOrdinaryBodyweightExercise() {
        XCTAssertEqual(ExerciseLibraryData.byName[Self.towelRow]?.isImprovised, true)
        XCTAssertEqual(ExerciseLibraryData.all.filter(\.isImprovised).map(\.name), [Self.towelRow],
                       "nur echte Behelfsuebungen tragen das Merkmal")
        for name in ["Plank", "Liegestütze", "Klimmzüge (weit)"] {
            XCTAssertEqual(ExerciseLibraryData.byName[name]?.isImprovised, false, "\(name) ist eine normale Uebung")
        }
        // Katalog-Hygiene: Haushaltsgegenstaende im Namen ohne Merkmal waeren eine vergessene Behelfsuebung.
        let householdWords = ["Handtuch", "Türrahmen", "Stuhl", "Tisch", "Sofa", "Couch", "Rucksack"]
        let forgotten = ExerciseLibraryData.all
            .filter { spec in !spec.isImprovised && householdWords.contains { spec.name.contains($0) } }
            .map(\.name)
        XCTAssertTrue(forgotten.isEmpty, "Behelfsuebungen ohne isImprovised: \(forgotten)")
    }

    func testImprovisedExerciseRanksBelowEveryRegularCandidateOfItsMuscle() throws {
        let towel = try XCTUnwrap(ExerciseLibraryData.byName[Self.towelRow])
        let profile = gymAssumption()
        var violations: [String] = []
        for level in Self.levels {
            let selection = PlanGeneratorTypeSelection(
                kind: .dumbbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: level,
                equipmentPool: profile.legacyEquipmentPreferences
            )
            let pool = PlanGenerator.strengthPool(for: selection, baselineBands: nil, equipmentProfile: profile)
            // Kein Ausschluss: die Behelfsuebung bleibt im Studio-Pool waehlbar - als letzte Ausweichmoeglichkeit.
            XCTAssertTrue(pool.contains { $0.name == towel.name }, "\(level): Behelfsuebung bleibt waehlbar")
            let regular = pool.filter { $0.primaryMuscle == towel.primaryMuscle && !$0.isImprovised }
            XCTAssertFalse(regular.isEmpty, "\(level): regulaere Ruecken-Uebungen im Studio-Pool")
            for goal in Self.goals {
                let towelScore = score(towel, level, goal: goal)
                for other in regular where score(other, level, goal: goal) <= towelScore {
                    violations.append("\(goal.rawValue)/\(level.rawValue): \(other.name) liegt nicht vor dem Handtuch-Rudern")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "Behelfsuebung vor regulaerer Uebung:\n" + violations.joined(separator: "\n"))
    }

    // MARK: - Pool: Kettlebell/Band nur auf ausdrueckliche Wahl (Matrix 6, 7, 8, 11)

    /// Wie im Plan-Assistenten: die ausdrueckliche Wahl hebt das Profil an (`UserEquipmentProfile.admitting`), der
    /// Generator nimmt das Profil, wie es ist - eine nur aus der Trainingsart abgeleitete Kategorie hebt nichts an.
    func testKettlebellAndBandEnterThePoolOnlyOnExplicitSelection() {
        let assumption = gymAssumption()
        let base = assumption.legacyEquipmentPreferences
        for (category, item) in [(Equipment.kettlebell, EquipmentItem.kettlebell), (.band, .resistanceBand)] {
            func pool(_ selected: Set<Equipment>, _ profile: UserEquipmentProfile) -> [ExerciseTemplateSpec] {
                PlanGenerator.strengthPool(
                    for: PlanGeneratorTypeSelection(
                        kind: .dumbbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .advanced, equipmentPool: selected
                    ),
                    baselineBands: nil, equipmentProfile: profile
                )
            }
            let selected = base.union([category])
            XCTAssertFalse(base.contains(category), "\(category) gehoert nicht zur Gym-Annahme")
            XCTAssertEqual(assumption.availability(for: item), .unknown, "\(item) bleibt in der Annahme unbekannt")
            XCTAssertFalse(pool(base, assumption).contains { $0.equipment == category },
                           "\(category) ohne ausdrueckliche Wahl nicht im Gym-Pool")
            XCTAssertFalse(pool(selected, assumption).contains { $0.equipment == category && needsAccessory($0, assumption) },
                           "\(category): der Generator hebt ein unbekanntes Geraet nicht selbst an")
            let admitted = assumption.admitting(categories: selected)
            XCTAssertTrue(pool(selected, admitted).contains { $0.equipment == category && needsAccessory($0, assumption) },
                          "\(category) ausdruecklich gewaehlt: Uebungen, die das Geraet brauchen, im Pool")
            var excluded = assumption
            excluded.availability[item] = .unavailable
            let excludedAdmitted = excluded.admitting(categories: selected)
            XCTAssertEqual(excludedAdmitted.availability(for: item), .unavailable, "\(item): `.unavailable` gewinnt immer")
            XCTAssertFalse(pool(selected, excludedAdmitted).contains { $0.equipment == category && needsAccessory($0, excluded) },
                           "\(category): ein ausdruecklicher Ausschluss gewinnt auch gegen die Auswahl")
        }
    }

    /// Dieselbe Regel im manuellen Ersetzen-Dialog des Plan-Assistenten: er reicht das angehobene Profil durch, die
    /// Suche (`ExerciseAlternativeFinder.alternatives`) nimmt es unveraendert.
    func testReplacementDialogHonoursExplicitKettlebellSelectionToo() {
        let kettlebellMuscles = Set(ExerciseLibraryData.all.filter { $0.equipment == .kettlebell }.map(\.primaryMuscle))
        // Je Muskel mit Kettlebell-Uebung ein Kurzhantel-Original; gezaehlt wird die Vereinigung aller Vorschlaege.
        let originals = kettlebellMuscles.compactMap { muscle in
            ExerciseLibraryData.all.first {
                $0.equipment == .dumbbell && !$0.isCardio && $0.primaryMuscle == muscle && $0.planPattern != .stretch
            }
        }
        XCTAssertFalse(originals.isEmpty, "Testaufbau: Kurzhantel-Originale vorhanden")
        let assumption = gymAssumption()
        let base = assumption.legacyEquipmentPreferences
        let selected = base.union([.kettlebell])
        func offered(_ pool: Set<Equipment>, _ profile: UserEquipmentProfile) -> [ExerciseTemplateSpec] {
            originals.flatMap { original in
                ExerciseAlternativeFinder.alternatives(
                    for: original.name, equipmentPool: pool, maxExperience: .advanced, profile: profile, limit: 500
                )
            }
        }
        XCTAssertFalse(offered(base, assumption).contains { $0.equipment == .kettlebell }, "ohne Wahl keine Kettlebell-Vorschlaege")
        XCTAssertFalse(offered(selected, assumption).contains { $0.equipment == .kettlebell && needsAccessory($0, assumption) },
                       "die Suche hebt ein unbekanntes Geraet nicht selbst an")
        XCTAssertTrue(
            offered(selected, assumption.admitting(categories: selected))
                .contains { $0.equipment == .kettlebell && needsAccessory($0, assumption) },
            "ausdruecklich gewaehlte Kettlebell: Alternativen duerfen sie enthalten"
        )
        var excluded = assumption
        excluded.availability[.kettlebell] = .unavailable
        XCTAssertFalse(
            offered(selected, excluded.admitting(categories: selected))
                .contains { $0.equipment == .kettlebell && needsAccessory($0, excluded) },
            "ein ausdruecklicher Ausschluss gewinnt auch im Ersetzen-Dialog"
        )
    }

    /// UI-Verdrahtung (wie die uebrigen Quelltext-Pins): der Plan-Assistent hebt das Profil mit der ausdruecklichen
    /// Wahl an und reicht dasselbe an Generator und Ersetzen-Dialog.
    func testPlanBuilderPassesTheAdmittedProfileToGeneratorAndReplaceDialog() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/DeltiqUI/Workout/PlanBuilderView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("preseededEquipmentProfile?.admitting(categories: equipmentPreferences)"))
        XCTAssertTrue(source.contains("equipmentProfile: planningEquipmentProfile,"), "Generator-Eingabe")
        XCTAssertTrue(source.contains("profile: planningEquipmentProfile,"), "Ersetzen-Dialog")
    }

    // MARK: - Plaene: Gym-Annahme (Matrix 1, 6, 11 + Vollstaendigkeit ueber Ziele und Tage)

    func testGymAssumptionPlansHaveNoImprovisedNoAccessoryAndStayComplete() {
        let profile = gymAssumption()
        let preferences = profile.legacyEquipmentPreferences
        var violations: [String] = []
        var beginnerCounts: [Equipment: Int] = [:]
        var plans = 0
        for goal in Self.goals {
            for days in 1...6 {
                for level in Self.levels {
                    guard let plan = built(goal: goal, days: days, level: level, preferences: preferences, profile: profile) else { continue }
                    plans += 1
                    let label = "\(goal.rawValue)/\(days) Tage/\(level.rawValue)"
                    for day in plan.result.days {
                        for exercise in day.spec.exercises {
                            guard let spec = ExerciseLibraryData.byName[exercise.name] else { continue }
                            if spec.isImprovised { violations.append("\(label): Behelfsuebung \(spec.name)") }
                            if spec.equipment == .kettlebell || spec.equipment == .band {
                                violations.append("\(label): \(spec.equipment.rawValue)-Uebung \(spec.name) ohne ausdrueckliche Wahl")
                            }
                            if level == .beginner { beginnerCounts[spec.equipment, default: 0] += 1 }
                        }
                    }
                    let report = PlanQualityAnalyzer.analyze(plan.result, input: plan.input)
                    for issue in report.issues where Self.structuralIssueCodes.contains(issue.code) {
                        violations.append("\(label): \(issue.code) \(issue.detail)")
                    }
                }
            }
        }
        let summary = beginnerCounts.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", ")
        print("=== Gym-Annahme, \(plans) Plaene; Einsteiger-Uebungen nach Geraet: \(summary)")
        XCTAssertTrue(violations.isEmpty, "Gym-Plaene mit Abweichungen (\(violations.count)):\n" + violations.joined(separator: "\n"))

        let machineAndCable = (beginnerCounts[.machine] ?? 0) + (beginnerCounts[.cable] ?? 0)
        XCTAssertGreaterThan(machineAndCable, beginnerCounts[.barbell] ?? 0,
                             "Einsteiger: Maschine/Kabel muessen vor der Langhantel ueberwiegen (\(summary))")
    }

    /// Beispielplaene fuer den Bericht: derselbe Fall wie im Fehler-Screenshot (Gym, gemischte Ausstattung).
    func testPrintRepresentativeGymPlansForBeginnerAndIntermediate() {
        let profile = gymAssumption()
        let preferences = profile.legacyEquipmentPreferences
        for level in [DifficultyLevel.beginner, .intermediate] {
            guard let plan = built(goal: .hybrid, days: 3, level: level, preferences: preferences, profile: profile) else {
                XCTFail("kein Plan fuer \(level)")
                continue
            }
            print("=== Beispielplan Gym-Annahme, hybrid, 3 Tage, \(level.rawValue):\n\(describe(plan.result))")
            XCTAssertFalse(plan.result.days.isEmpty)
            let names = plan.result.days.flatMap { $0.spec.exercises.map(\.name) }
            XCTAssertFalse(names.contains(Self.towelRow), "keine Behelfsuebung im Gym-Plan")
        }
    }

    /// Matrix 3: gibt es nur Langhantel, bleibt sie moeglich - die Einsteiger-Praeferenz ist kein Ausschluss.
    func testOnlyBarbellPoolStillProducesAPlanForBeginners() {
        let profile = gymAssumption()
        guard let plan = built(goal: .strength, days: 3, level: .beginner, preferences: [.barbell], profile: profile) else {
            return XCTFail("kein Plan")
        }
        let exercises = plan.result.days.flatMap { $0.spec.exercises }
        XCTAssertFalse(exercises.isEmpty, "Langhantel-Pool darf nicht leer werden")
        XCTAssertTrue(exercises.allSatisfy { equipment(of: $0) == .barbell }, "nur Langhantel-Uebungen:\n\(describe(plan.result))")
    }

    /// Matrix 11: ausdrueckliche Geraeteausschluesse bleiben vorrangig - fuer jede Erfahrung, jedes Ziel.
    func testExplicitEquipmentExclusionsAreNeverPlanned() {
        let profile = gymAssumption(excluding: [.cableStation, .machineStation])
        let preferences = profile.legacyEquipmentPreferences
        XCTAssertFalse(preferences.contains(.cable))
        XCTAssertFalse(preferences.contains(.machine))
        var violations: [String] = []
        for goal in Self.goals {
            for level in Self.levels {
                guard let plan = built(goal: goal, days: 4, level: level, preferences: preferences, profile: profile) else { continue }
                for exercise in plan.result.days.flatMap({ $0.spec.exercises }) {
                    let used = equipment(of: exercise)
                    if used == .cable || used == .machine { violations.append("\(goal.rawValue)/\(level.rawValue): \(exercise.name)") }
                }
                if PlanEquipmentChecker.check(days: plan.result.days.map(\.spec), against: profile).isUnavailable {
                    violations.append("\(goal.rawValue)/\(level.rawValue): Plan verletzt das Profil\n\(describe(plan.result))")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "ausgeschlossene Geraete geplant:\n" + violations.joined(separator: "\n"))
    }

    /// Matrix 7/8 auf Plan-Ebene: mit ausdruecklich gewaehlter Kettlebell/Band ist der Plan stimmig zum Pool
    /// (kein `notInPool`), ohne Zwang zu einer kuenstlichen Geraete-Verteilung.
    func testPlansWithExplicitKettlebellAndBandStayConsistentWithThePool() {
        let profile = gymAssumption()
        let preferences = profile.legacyEquipmentPreferences.union([.kettlebell, .band])
        let admitted = profile.admitting(categories: preferences)
        var violations: [String] = []
        for goal in Self.goals {
            for level in Self.levels {
                guard let plan = built(goal: goal, days: 4, level: level, preferences: preferences, profile: admitted) else { continue }
                let report = PlanQualityAnalyzer.analyze(plan.result, input: plan.input)
                for issue in report.issues where Self.structuralIssueCodes.contains(issue.code) {
                    violations.append("\(goal.rawValue)/\(level.rawValue): \(issue.code) \(issue.detail)")
                }
                if PlanEquipmentChecker.check(days: plan.result.days.map(\.spec), against: profile).isUnavailable {
                    violations.append("\(goal.rawValue)/\(level.rawValue): Plan verletzt das Profil")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "Plaene mit Kettlebell/Band-Wahl:\n" + violations.joined(separator: "\n"))
    }

    // MARK: - Heim-Training (Matrix 9)

    /// Heim-Training behaelt Heim-/Koerpergewichts-Uebungen: die Behelfsuebung bleibt waehlbar, und ein Plan ohne
    /// Ausstattung bleibt ein vollstaendiger Koerpergewichtsplan.
    func testHomeTrainingKeepsHomeAndBodyweightExercises() {
        var bar = UserEquipmentProfile()
        bar.availability[.pullUpBar] = .available
        bar.confirmRemainingAsUnavailable()
        let barPool = PlanGenerator.strengthPool(
            for: PlanGeneratorTypeSelection(kind: .bodyweight, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .beginner),
            baselineBands: nil, equipmentProfile: bar
        )
        XCTAssertTrue(barPool.contains { $0.name == Self.towelRow }, "Heim mit Klimmzugstange: Behelfsuebung bleibt waehlbar")
        XCTAssertTrue(barPool.contains { $0.equipment == .bodyweight && !$0.isImprovised }, "normale Koerpergewichts-Uebungen bleiben")

        var none = UserEquipmentProfile()
        none.confirmRemainingAsUnavailable()
        var violations: [String] = []
        for goal in Self.goals {
            for level in Self.levels {
                for profile in [none, bar] {
                    guard let plan = built(
                        goal: goal, days: 3, level: level, preferences: profile.legacyEquipmentPreferences, profile: profile
                    ) else { continue }
                    let report = PlanQualityAnalyzer.analyze(plan.result, input: plan.input)
                    for issue in report.issues where Self.structuralIssueCodes.contains(issue.code) {
                        violations.append("\(goal.rawValue)/\(level.rawValue): \(issue.code) \(issue.detail)")
                    }
                    for exercise in plan.result.days.flatMap({ $0.spec.exercises }) where equipment(of: exercise) != .bodyweight {
                        violations.append("\(goal.rawValue)/\(level.rawValue): \(exercise.name) ist kein Koerpergewicht")
                    }
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "Heim-Plaene mit Abweichungen:\n" + violations.joined(separator: "\n"))
    }
}
