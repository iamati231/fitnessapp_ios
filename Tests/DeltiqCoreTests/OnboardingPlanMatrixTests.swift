import XCTest
@testable import DeltiqCore

/// Phase 4 (Issue #311): vollstaendige Testmatrix ueber die REALE Onboarding-Pipeline
/// (Antworten -> `QuizAnswers` -> `PlanMatchmaker` -> `PlanSelectionResolver` + Baseline-
/// Substitution bzw. Builder-Fallback -> `GoalDrivenPlanSelectionBuilder` -> `PlanGenerator`)
/// samt inhaltlicher Bewertung durch `PlanQualityAnalyzer`. Ein Test ist hier nie allein
/// deshalb gruen, weil die richtige Tagesanzahl herauskam: Equipment, Baseline-Band,
/// Uebungs-/Satz-Sanity, Abdeckung und Zeitbudget gehen in jedes Urteil ein.
///
/// Urteile je Kombination: PASS, CONFLICT (Katalog/Zeit/unbestaetigtes Equipment verhindern
/// ein besseres Ergebnis, der Nutzer sieht es) oder FAIL (die App haette es besser machen
/// koennen). Nur FAIL laesst einen Test scheitern; alle Urteile samt Begruendung landen im
/// CI-Log (Grundlage des Abschlussberichts).
///
/// Spiegelt `OnboardingView.planMatchAnswers` / `rankedPlanResult` / den eingebetteten
/// `PlanBuilderView`: `equipmentPreferences` der Matcher-Antworten ist die Legacy-Projektion
/// nur bei bestaetigter Erfassung, `equipmentProfile` immer der effektive Planungskontext,
/// der Builder wird aus `builderEquipmentPreferences` vorbelegt.
final class OnboardingPlanMatrixTests: XCTestCase {

    // MARK: - Szenario-Bausteine

    struct Shape {
        let name: String
        let environment: EnvironmentType
        let profile: UserEquipmentProfile
        let confirmed: Bool
    }

    private static func profile(_ items: [EquipmentItem], counts: [EquipmentItem: Int] = [:]) -> UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        for item in items { profile.availability[item] = .available }
        for (item, count) in counts { profile.counts[item] = count }
        profile.confirmRemainingAsUnavailable()
        return profile
    }

    static let gymAssumption = Shape(name: "Gym (Standardannahme)", environment: .gym, profile: UserEquipmentProfile(), confirmed: false)
    static let homeGym = Shape(
        name: "Home-Gym (KH+Bank+Stange)", environment: .homeGym,
        profile: profile([.dumbbell, .adjustableBench, .pullUpBar], counts: [.dumbbell: 2]), confirmed: true
    )
    static let noEquipment = Shape(name: "Ohne Equipment", environment: .noEquipment, profile: profile([]), confirmed: true)

    static let machinesOnly = Shape(name: "Gym nur Maschinen", environment: .gym, profile: profile([.machineStation]), confirmed: true)
    static let cableOnly = Shape(name: "Gym nur Kabelzug", environment: .gym, profile: profile([.cableStation]), confirmed: true)
    static let bandsOnly = Shape(name: "Home-Gym nur Baender", environment: .homeGym, profile: profile([.resistanceBand]), confirmed: true)
    static let barbellNoRack = Shape(
        name: "Home-Gym Langhantel ohne Rack", environment: .homeGym,
        profile: profile([.barbell, .adjustableBench]), confirmed: true
    )
    static let dumbbellsOnly = Shape(
        name: "Home-Gym nur Kurzhanteln", environment: .homeGym,
        profile: profile([.dumbbell], counts: [.dumbbell: 2]), confirmed: true
    )
    static let dumbbellKettlebell = Shape(
        name: "Home-Gym KH+KB", environment: .homeGym,
        profile: profile([.dumbbell, .kettlebell], counts: [.dumbbell: 2, .kettlebell: 1]), confirmed: true
    )
    static let laterDecide = Shape(name: "Home-Gym (spaeter entscheiden)", environment: .homeGym, profile: UserEquipmentProfile(), confirmed: false)

    // Randprofile (Abnahme-Nachbesserung Phase 4): minimale Ausstattung, wie reale Nutzer sie haben.
    static let singleDumbbell = Shape(
        name: "Home-Gym eine Kurzhantel", environment: .homeGym,
        profile: profile([.dumbbell], counts: [.dumbbell: 1]), confirmed: true
    )
    static let flatBenchOnly = Shape(
        name: "Home-Gym nur Flachbank", environment: .homeGym,
        profile: profile([.flatBench]), confirmed: true
    )
    static let kettlebellOnly = Shape(
        name: "Home-Gym nur Kettlebell", environment: .homeGym,
        profile: profile([.kettlebell], counts: [.kettlebell: 1]), confirmed: true
    )

    /// Standard-Ausstattung je Trainingsort fuer die 378 Grundkombinationen.
    static func baseShape(for environment: EnvironmentType) -> Shape {
        switch environment {
        case .gym:         return gymAssumption
        case .homeGym:     return homeGym
        case .noEquipment: return noEquipment
        }
    }

    static let extendedShapes: [Shape] = [
        gymAssumption, machinesOnly, cableOnly, homeGym, bandsOnly, barbellNoRack,
        dumbbellsOnly, dumbbellKettlebell, laterDecide, noEquipment,
        singleDumbbell, flatBenchOnly, kettlebellOnly
    ]

    static let bandVariants: [(name: String, bands: BaselineBands)] = [
        ("conservative", .conservative),
        ("veryLow", BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)),
        ("high", BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high)),
        ("mixed", BaselineBands(push: .veryLow, legs: .high, pull: .low, core: .moderate, cardio: .unknown))
    ]

    struct Scenario {
        var goal: TrainingGoal
        var level: ExperienceLevel
        var track: ExperienceTrack
        var days: Int
        var shape: Shape
        var modality: EnduranceModality?
        var minutes: Int = 45
        /// `true` = der Nutzer hat diese Dauer VORGEGEBEN (Builder-Schritt "Dauer"): dann gilt sie auch
        /// fuer angebotene Vorlagen (`QuizAnswers.sessionMinutes`, `overBudget`). `false` = Standard ohne
        /// Vorgabe (heute der Onboarding-Normalfall) - kein Budget, das eine Vorlage verletzen koennte.
        var budgetGiven = false
        var bands: BaselineBands = .conservative
        var bandName: String = "conservative"

        var label: String {
            "\(goal.rawValue)/\(shape.name)/\(level.rawValue)/\(track.rawValue)/\(days)d/\(minutes)min\(budgetGiven ? "(Vorgabe)" : "")/\(bandName)"
                + (modality.map { "/\($0.rawValue)" } ?? "")
        }
    }

    static func defaultTrack(for level: ExperienceLevel) -> ExperienceTrack {
        level == .beginner ? .starter : .experienced
    }

    static func defaultModality(for goal: TrainingGoal) -> EnduranceModality? {
        goal == .endurance || goal == .hybrid ? .running : nil
    }

    static func scenario(
        _ goal: TrainingGoal, _ level: ExperienceLevel, days: Int, shape: Shape,
        track: ExperienceTrack? = nil, modality: EnduranceModality? = nil, minutes: Int = 45
    ) -> Scenario {
        Scenario(
            goal: goal, level: level, track: track ?? defaultTrack(for: level), days: days, shape: shape,
            modality: modality ?? defaultModality(for: goal), minutes: minutes
        )
    }

    // MARK: - Pipeline

    struct Outcome {
        let scenario: Scenario
        let path: String
        let issues: [PlanQualityReport.Finding]
        let limitations: [PlanQualityReport.Finding]
        let days: [DaySpec]
        /// Geschaetzte Dauer je Krafttag in Minuten (siehe `PlanQualityReport.estimatedSessionMinutes`).
        var sessionMinutes: [Int] = []

        /// Eine Einschraenkung OHNE Oberflaeche (`userSurface == nil`) - oder ein Abdeckungs-Hinweis ohne
        /// Gegenstand - ist kein hinnehmbarer CONFLICT, sondern ein App-Defekt: der Nutzer erfaehrt nichts.
        var invisibleConflicts: [PlanQualityReport.Finding] {
            limitations.filter { $0.userSurface == nil || ($0.userSurface == .coverageNotice && $0.subject == nil) }
        }
        /// Alle FAIL-Befunde: Plan-Defekte plus unsichtbare Konflikte.
        var allIssues: [PlanQualityReport.Finding] {
            issues + invisibleConflicts.map {
                PlanQualityReport.Finding(code: "invisibleConflict", detail: "\($0.code): \($0.detail)")
            }
        }
        var verdict: PlanQualityReport.Verdict { allIssues.isEmpty ? (limitations.isEmpty ? .pass : .conflict) : .fail }
        var reason: String {
            (allIssues.map { "FAIL:" + $0.code }
                + limitations.map { "LIMIT:" + $0.code + "@" + ($0.userSurface?.rawValue ?? "UNSICHTBAR") }).joined(separator: " ")
        }
        var isBuilder: Bool { path == "builder" }
    }

    private static func context(_ s: Scenario) -> EquipmentPlanningContext {
        EquipmentPlanningResolver.resolve(
            environment: s.shape.environment, individualProfile: s.shape.profile, confirmedComplete: s.shape.confirmed
        )
    }

    /// Spiegelt `OnboardingView.planMatchAnswers`.
    private static func answers(_ s: Scenario, _ context: EquipmentPlanningContext) -> QuizAnswers {
        QuizAnswers(
            goal: s.goal, experience: s.level, preferredDays: s.days, environment: s.shape.environment,
            equipmentPreferences: s.shape.confirmed ? s.shape.profile.legacyEquipmentPreferences : [],
            equipmentProfile: context.effectiveProfile, enduranceModality: s.modality,
            sessionMinutes: s.budgetGiven ? s.minutes : nil
        )
    }

    private static func rankedTemplates(_ s: Scenario, _ context: EquipmentPlanningContext) -> [ProgramTemplate] {
        PlanMatchmaker.rankPlansDetailed(
            for: answers(s, context), templates: ProgramTemplates.all, experienceTrack: s.track
        ).templates
    }

    /// Loest ein Template wie die Vorschau auf (Equipment-Aufloesung, dann Baseline-Substitution).
    private static func resolvedOutcome(_ template: ProgramTemplate, _ s: Scenario, _ context: EquipmentPlanningContext) -> Outcome {
        let resolved = PlanSelectionResolver.resolve(
            template: template, profile: context.effectiveProfile,
            context: SubstitutionContext(goal: s.goal, experienceTrack: s.track)
        ).withBaselineSubstitution(bands: s.bands)
        let report = PlanQualityAnalyzer.analyze(
            resolved: resolved, requestedDays: s.days, profile: context.effectiveProfile, bands: s.bands,
            sessionBudgetMinutes: s.budgetGiven ? s.minutes : nil
        )
        return Outcome(
            scenario: s, path: "template:" + template.id, issues: report.issues,
            limitations: report.limitations, days: resolved.days, sessionMinutes: report.estimatedSessionMinutes
        )
    }

    /// Top-Empfehlung des Matchmakers (das, was "Fertig" ohne eigene Auswahl uebernimmt) -
    /// `nil` heisst: kein passendes Template, die UI zeigt nur den Builder-CTA.
    static func templateOutcome(_ s: Scenario) -> Outcome? {
        let context = context(s)
        return rankedTemplates(s, context).first.map { resolvedOutcome($0, s, context) }
    }

    /// ALLE Plaene, die der Nutzer in der Vorschau waehlen koennte (nicht nur der erste).
    static func offeredOutcomes(_ s: Scenario) -> [Outcome] {
        let context = context(s)
        return rankedTemplates(s, context).map { resolvedOutcome($0, s, context) }
    }

    /// Der eingebettete Builder (`PlanBuilderView.currentInput`, Ziel-Pfad).
    static func builderOutcome(_ s: Scenario) -> Outcome {
        let context = context(s)
        let preferences = context.builderEquipmentPreferences
        let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
            goal: s.goal, enduranceModality: s.modality, totalDaysPerWeek: s.days,
            sessionDurationMinutes: s.minutes, experience: s.level.asDifficultyLevel,
            equipmentPreferences: preferences
        )
        let input = PlanGeneratorInput(
            selections: selections, equipmentPreferences: preferences, usesFixedWeekdays: false,
            trainingGoal: s.goal, baselineBands: s.bands, equipmentProfile: context.effectiveProfile,
            experienceTrack: s.track
        )
        let result = PlanGenerator.generate(from: input)
        let report = PlanQualityAnalyzer.analyze(result, input: input)
        var limitations = report.limitations
        if let conflict = GoalDrivenPlanSelectionBuilder.distributionConflict(
            goal: s.goal, enduranceModality: s.modality, totalDaysPerWeek: s.days
        ) {
            // Die UI blockiert die Uebernahme und bietet vier Aufloesungen an - sichtbar, kein Fehler.
            limitations.append(.init(code: "distributionConflict", detail: "\(conflict.requiredDays) Tage noetig, \(conflict.availableDays) gewaehlt"))
        }
        return Outcome(
            scenario: s, path: "builder", issues: report.issues, limitations: limitations,
            days: result.days.map(\.spec), sessionMinutes: report.estimatedSessionMinutes
        )
    }

    static func recommended(_ s: Scenario) -> Outcome {
        templateOutcome(s) ?? builderOutcome(s)
    }

    // MARK: - Berichte

    private static func codeCounts(_ findings: [[String]]) -> String {
        var counts: [String: Int] = [:]
        for code in findings.flatMap({ $0 }) { counts[code, default: 0] += 1 }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
    }

    private static func summary(_ title: String, _ outcomes: [Outcome]) -> String {
        let pass = outcomes.filter { $0.verdict == .pass }.count
        let conflict = outcomes.filter { $0.verdict == .conflict }.count
        let fail = outcomes.filter { $0.verdict == .fail }.count
        let templates = outcomes.filter { !$0.isBuilder }.count
        var lines = [
            "=== \(title): \(outcomes.count) Kombinationen -> PASS \(pass), CONFLICT \(conflict), FAIL \(fail) (Template-Pfad \(templates), Builder-Pfad \(outcomes.count - templates))"
        ]
        lines.append("    LIMIT-Codes: " + codeCounts(outcomes.map { $0.limitations.map(\.code) }))
        lines.append("    FAIL-Codes:  " + codeCounts(outcomes.map { $0.allIssues.map(\.code) }))
        // CONFLICT ist KEINE erfolgreiche Abdeckung, solange der Nutzer ihn nicht sieht: hier steht, WO er ihn sieht.
        lines.append("    sichtbar ueber: " + codeCounts(outcomes.map { $0.limitations.map { $0.userSurface?.rawValue ?? "UNSICHTBAR" } }))
        lines.append("    CONFLICT-Gegenstand: " + codeCounts(outcomes.map { outcome in
            outcome.limitations.compactMap { finding in finding.subject.map { finding.code + "[" + $0.key + "]" } }
        }))
        return lines.joined(separator: "\n")
    }

    private static func failureMessage(_ title: String, _ outcomes: [Outcome]) -> String? {
        let failed = outcomes.filter { $0.verdict == .fail }
        guard !failed.isEmpty else { return nil }
        var byCode: [String: [(Outcome, String)]] = [:]
        for outcome in failed {
            for issue in outcome.allIssues { byCode[issue.code, default: []].append((outcome, issue.detail)) }
        }
        var lines = ["\(title): \(failed.count) von \(outcomes.count) Kombinationen mit FAIL"]
        for code in byCode.keys.sorted() {
            let entries = byCode[code] ?? []
            lines.append("  \(code) x\(entries.count)")
            for (outcome, detail) in entries.prefix(4) {
                lines.append("    - \(outcome.scenario.label) [\(outcome.path)]: \(detail)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func report(_ title: String, _ outcomes: [Outcome], rows: Bool = false) {
        print(Self.summary(title, outcomes))
        if rows {
            for outcome in outcomes {
                print("  [\(outcome.verdict.rawValue)] \(outcome.scenario.label) -> \(outcome.path) \(outcome.reason)")
            }
        }
        if let message = Self.failureMessage(title, outcomes) { XCTFail(message) }
    }

    static func describe(_ days: [DaySpec]) -> String {
        days.map { day in
            let items = day.exercises.map { exercise -> String in
                if exercise.isCardio {
                    let target = exercise.targetDurationMinutes.map { "\($0) min" }
                        ?? exercise.targetDistanceKm.map { "\($0) km" } ?? "-"
                    return "\(exercise.name) [\(target)]"
                }
                return "\(exercise.name) \(exercise.sets)x\(exercise.repsMin)-\(exercise.repsMax) @\(exercise.restSeconds)s RIR\(exercise.targetRir)"
            }
            return "    \(day.sequenceIndex). \(day.name): " + items.joined(separator: "; ")
        }.joined(separator: "\n")
    }

    private func printPersona(_ number: Int, _ title: String, _ outcomes: [Outcome], label: String = "PERSONA") {
        print("=== \(label) \(number): \(title)")
        for outcome in outcomes {
            print("  [\(outcome.verdict.rawValue)] \(outcome.path) \(outcome.reason)")
            // Was der Nutzer dazu sieht: Hinweis-Gegenstaende (`PlanCoverageNotice`) und Oberflaechen.
            let notices = PlanCoverageNotice.notices(from: outcome.limitations)
            if !notices.isEmpty {
                print("    Hinweise fuer den Nutzer: " + notices.map { $0.id }.joined(separator: ", "))
            }
            print(Self.describe(outcome.days))
        }
    }

    // MARK: - Plan-Hilfen

    private static func strengthExercises(_ days: [DaySpec]) -> [ExerciseSpec] {
        days.filter { $0.timeFormat == nil }.flatMap(\.exercises).filter { !$0.isCardio && $0.role == .workingSet }
    }

    private static func equipmentCategories(_ days: [DaySpec]) -> Set<Equipment> {
        Set(strengthExercises(days).compactMap { ExerciseLibraryData.byName[$0.name]?.equipment })
    }

    private func assertSound(
        _ outcome: Outcome, days: Int, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertNotEqual(outcome.verdict, .fail, "\(outcome.scenario.label) [\(outcome.path)]: \(outcome.reason)\n\(Self.describe(outcome.days))", file: file, line: line)
        if !outcome.limitations.contains(where: { $0.code == "emptyPool" || $0.code == "distributionConflict" }) {
            XCTAssertEqual(outcome.days.count, days, "\(outcome.scenario.label) [\(outcome.path)]: Tagesanzahl", file: file, line: line)
        }
        XCTAssertFalse(outcome.days.contains { $0.exercises.isEmpty }, "\(outcome.scenario.label) [\(outcome.path)]: leerer Tag", file: file, line: line)
    }

    private func assertNoStretchOrUnavailableEquipment(
        _ outcome: Outcome, profile: UserEquipmentProfile, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertFalse(
            PlanEquipmentChecker.check(days: outcome.days, against: profile).isUnavailable,
            "\(outcome.scenario.label) [\(outcome.path)]: Equipment verletzt\n\(Self.describe(outcome.days))", file: file, line: line
        )
    }

    // MARK: - 378 Grundkombinationen

    private static var baseScenarios: [Scenario] {
        var result: [Scenario] = []
        for days in 1...7 {
            for goal in TrainingGoal.allCases {
                for environment in EnvironmentType.allCases {
                    for level in ExperienceLevel.allCases {
                        result.append(scenario(goal, level, days: days, shape: baseShape(for: environment)))
                    }
                }
            }
        }
        return result
    }

    func testBaseMatrixHas378CombinationsAndNoneFailsOnTheRecommendedPath() {
        let scenarios = Self.baseScenarios
        XCTAssertEqual(scenarios.count, 378, "7 Tage x 6 Ziele x 3 Orte x 3 Stufen")
        report("Grundmatrix, empfohlener Pfad", scenarios.map(Self.recommended), rows: true)
    }

    func testBaseMatrixNoneFailsOnTheBuilderPathEither() {
        // "Eigenen Plan bauen" ist fuer jede Antwortkombination erreichbar, nicht nur ohne Template.
        report("Grundmatrix, Builder-Pfad", Self.baseScenarios.map(Self.builderOutcome), rows: false)
    }

    func testBaseMatrixEveryOfferedTemplateIsSound() {
        // Die Vorschau bietet ALLE gerankten Plaene zur Wahl an, nicht nur den ersten.
        let offered = Self.baseScenarios.flatMap(Self.offeredOutcomes)
        let combinationsWithAnOffer = Set(offered.map { $0.scenario.label }).count
        print("=== Grundmatrix: \(offered.count) angebotene Plaene in \(combinationsWithAnOffer) von 378 Kombinationen")
        report("Grundmatrix, alle angebotenen Plaene", offered)
    }

    func testEveryProgramTemplateIsFreeOfObjectiveDefects() {
        // Unabhaengig vom Ranking: kein Katalogplan darf einen objektiven Defekt tragen
        // (Haltezeit statt Wdh., unsinnige Saetze/Pausen/RIR, doppelte Uebung, unbekannter Name).
        let profile = UserEquipmentProfile.gymFull
        let bands = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high)
        var failures: [String] = []
        for template in ProgramTemplates.all {
            let resolved = PlanSelectionResolver.resolve(
                template: template, profile: profile,
                context: SubstitutionContext(goal: template.targetGoals.first ?? .functional, experienceTrack: .experienced)
            ).withBaselineSubstitution(bands: bands)
            let report = PlanQualityAnalyzer.analyze(
                resolved: resolved, requestedDays: template.daysPerWeek, profile: profile, bands: bands
            )
            print("  [\(report.verdict.rawValue)] \(template.id): \(report.summary)")
            failures += report.issues.map { "\(template.id): \($0.code) \($0.detail)" }
        }
        XCTAssertTrue(failures.isEmpty, "Katalogplaene mit objektiven Defekten:\n" + failures.joined(separator: "\n"))
    }

    // MARK: - Erweiterungen: Equipment-Profile, Dauern, Baseline-Bands, Tracks, Ausdauerdisziplinen

    /// Alle Trainingsdauern, die der Builder-Schritt "Dauer" sinnvoll anbietet (15...120 Min., Schritt 5):
    /// die kurzen Randdauern 15/20 Minuten, die ueblichen 30/45/60 und die lange 90.
    static let sessionDurations = [15, 20, 30, 45, 60, 90]

    func testExtendedMatrixEquipmentProfilesAndSessionDurations() {
        var outcomes: [Outcome] = []
        for shape in Self.extendedShapes {
            for days in 1...7 {
                for goal in TrainingGoal.allCases {
                    for level in ExperienceLevel.allCases {
                        let base = Self.scenario(goal, level, days: days, shape: shape)
                        if let template = Self.templateOutcome(base) { outcomes.append(template) }
                        for minutes in Self.sessionDurations {
                            var s = base
                            s.minutes = minutes
                            s.budgetGiven = true
                            outcomes.append(Self.builderOutcome(s))
                        }
                    }
                }
            }
        }
        report("Erweiterung: 13 Equipment-Profile x 6 Dauern", outcomes)
    }

    func testExtendedMatrixOfferedTemplatesRespectTheStatedDuration() {
        // Hat der Nutzer eine Dauer vorgegeben, gilt das Zeitbudget AUCH fuer angebotene kuratierte Vorlagen:
        // der Matchmaker bietet keine an, deren laengster Tag es ueberschreitet (sonst `overBudget` = FAIL);
        // wo keine passt, bleibt der Builder-CTA. Gegenprobe: ohne Vorgabe werden mindestens so viele angeboten.
        var withBudget: [Outcome] = []
        var offeredWithBudget = 0
        var offeredWithoutBudget = 0
        for shape in [Self.gymAssumption, Self.homeGym, Self.noEquipment, Self.dumbbellsOnly, Self.kettlebellOnly] {
            for days in 1...7 {
                for goal in TrainingGoal.allCases {
                    for level in ExperienceLevel.allCases {
                        let base = Self.scenario(goal, level, days: days, shape: shape)
                        offeredWithoutBudget += Self.offeredOutcomes(base).count
                        for minutes in Self.sessionDurations {
                            var s = base
                            s.minutes = minutes
                            s.budgetGiven = true
                            let offered = Self.offeredOutcomes(s)
                            offeredWithBudget += offered.count
                            withBudget += offered
                        }
                    }
                }
            }
        }
        print("=== Vorlagen vs. vorgegebene Dauer: \(offeredWithBudget) angebotene Vorlagen bei Vorgabe (6 Dauern), "
              + "ohne Vorgabe waeren es \(offeredWithoutBudget * Self.sessionDurations.count)")
        XCTAssertLessThanOrEqual(offeredWithBudget, offeredWithoutBudget * Self.sessionDurations.count)
        report("Erweiterung: angebotene Vorlagen x vorgegebene Dauer", withBudget)
    }

    func testExtendedMatrixBaselineBands() {
        var outcomes: [Outcome] = []
        for shape in [Self.gymAssumption, Self.homeGym, Self.noEquipment] {
            for days in 1...7 {
                for goal in TrainingGoal.allCases {
                    for level in ExperienceLevel.allCases {
                        for variant in Self.bandVariants {
                            var s = Self.scenario(goal, level, days: days, shape: shape)
                            s.bands = variant.bands
                            s.bandName = variant.name
                            outcomes.append(Self.recommended(s))
                            outcomes.append(Self.builderOutcome(s))
                        }
                    }
                }
            }
        }
        report("Erweiterung: Baseline-Bands", outcomes)
    }

    func testExtendedMatrixExperienceTracks() {
        var outcomes: [Outcome] = []
        for shape in [Self.gymAssumption, Self.homeGym, Self.noEquipment] {
            for days in 1...7 {
                for goal in TrainingGoal.allCases {
                    for track in ExperienceTrack.allCases {
                        let level = track.asExperienceLevel
                        let s = Self.scenario(goal, level, days: days, shape: shape, track: track)
                        outcomes.append(Self.recommended(s))
                        outcomes.append(Self.builderOutcome(s))
                    }
                }
            }
        }
        report("Erweiterung: ExperienceTracks", outcomes)
    }

    func testExtendedMatrixEnduranceDisciplines() {
        var outcomes: [Outcome] = []
        for shape in [Self.gymAssumption, Self.homeGym, Self.noEquipment] {
            for days in 1...7 {
                for goal in [TrainingGoal.endurance, .hybrid] {
                    for modality in EnduranceModality.allCases {
                        for level in ExperienceLevel.allCases {
                            let s = Self.scenario(goal, level, days: days, shape: shape, modality: modality)
                            outcomes.append(Self.recommended(s))
                            outcomes.append(Self.builderOutcome(s))
                        }
                    }
                }
            }
        }
        report("Erweiterung: Ausdauerdisziplinen", outcomes)
        // Jede gewaehlte Disziplin braucht einen Tag - ausser die UI meldet den Konflikt.
        for outcome in outcomes where outcome.isBuilder && !outcome.limitations.contains(where: { $0.code == "distributionConflict" }) {
            guard let modality = outcome.scenario.modality else { continue }
            let kinds = Set(outcome.days.compactMap(\.enduranceSportKind))
            XCTAssertTrue(
                Set(modality.trainingTypeKinds).isSubset(of: kinds),
                "\(outcome.scenario.label): Disziplin fehlt ohne gemeldeten Konflikt\n\(Self.describe(outcome.days))"
            )
        }
    }

    // MARK: - Personas (Issue #311)

    func testPersona01GymWeightLossTwoDaysBeginner() {
        let s = Self.scenario(.weightLoss, .beginner, days: 2, shape: Self.gymAssumption)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(1, "Gym, Abnehmen, 2 Tage, Anfaenger", [recommended, builder])
        assertSound(recommended, days: 2)
        assertSound(builder, days: 2)
        // Regression: der Builder machte aus einem unbestaetigten Gym einen reinen Koerpergewichtsplan.
        XCTAssertNotEqual(Self.equipmentCategories(builder.days), [.bodyweight],
                          "Gym-Annahme muss auch im Builder Geraete nutzen\n\(Self.describe(builder.days))")
    }

    func testPersona02GymHypertrophyTwoDaysAdvanced() {
        let s = Self.scenario(.hypertrophy, .advanced, days: 2, shape: Self.gymAssumption)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(2, "Gym, Muskelaufbau, 2 Tage, Fortgeschrittener", [recommended, builder])
        assertSound(recommended, days: 2)
        assertSound(builder, days: 2)
    }

    func testPersona03HomeGymDumbbellsOneDayHypertrophy() {
        let s = Self.scenario(.hypertrophy, .intermediate, days: 1, shape: Self.dumbbellsOnly)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(3, "Home-Gym, Kurzhanteln, 1 Tag, Muskelaufbau", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 1)
            assertNoStretchOrUnavailableEquipment(outcome, profile: Self.dumbbellsOnly.profile)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: [.dumbbell, .bodyweight]),
                          "nur Kurzhantel/Koerpergewicht erlaubt\n\(Self.describe(outcome.days))")
            XCTAssertGreaterThanOrEqual(Self.strengthExercises(outcome.days).count, 5, "ein einzelner Tag muss den ganzen Koerper tragen")
        }
    }

    func testPersona04NoEquipmentTwoDaysWeightLoss() {
        let s = Self.scenario(.weightLoss, .beginner, days: 2, shape: Self.noEquipment)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(4, "Ohne Equipment, 2 Tage, Abnehmen", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 2)
            assertNoStretchOrUnavailableEquipment(outcome, profile: Self.noEquipment.profile)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: [.bodyweight]),
                          "ohne Equipment nur Koerpergewicht\n\(Self.describe(outcome.days))")
        }
    }

    func testPersona05GymMachinesOnlyThreeDaysBeginner() {
        let s = Self.scenario(.hypertrophy, .beginner, days: 3, shape: Self.machinesOnly)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(5, "Gym, ausschliesslich Maschinen, 3 Tage, Anfaenger", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 3)
            assertNoStretchOrUnavailableEquipment(outcome, profile: Self.machinesOnly.profile)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: [.machine, .bodyweight]),
                          "nur Maschinen/Koerpergewicht erlaubt\n\(Self.describe(outcome.days))")
        }
    }

    func testPersona06HomeGymBandsOnlyThreeDays() {
        let s = Self.scenario(.hypertrophy, .intermediate, days: 3, shape: Self.bandsOnly)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(6, "Home-Gym, ausschliesslich Widerstandsbaender, 3 Tage", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 3)
            assertNoStretchOrUnavailableEquipment(outcome, profile: Self.bandsOnly.profile)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: [.band, .bodyweight]),
                          "nur Band/Koerpergewicht erlaubt\n\(Self.describe(outcome.days))")
        }
    }

    func testPersona07GymCableOnlyFourDays() {
        let s = Self.scenario(.hypertrophy, .intermediate, days: 4, shape: Self.cableOnly)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(7, "Gym, ausschliesslich Kabelzug, 4 Tage", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 4)
            assertNoStretchOrUnavailableEquipment(outcome, profile: Self.cableOnly.profile)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: [.cable, .bodyweight]),
                          "nur Kabel/Koerpergewicht erlaubt\n\(Self.describe(outcome.days))")
        }
    }

    func testPersona08HomeGymBarbellWithoutRack() {
        let s = Self.scenario(.hypertrophy, .intermediate, days: 3, shape: Self.barbellNoRack)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(8, "Home-Gym, Langhantel ohne Rack (3 Tage)", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 3)
            // Kein Arbeitssatz darf ein Rack voraussetzen (Kniebeuge im Rack, Bankdruecken mit Safety-Pins).
            assertNoStretchOrUnavailableEquipment(outcome, profile: Self.barbellNoRack.profile)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: [.barbell, .bodyweight]),
                          "nur Langhantel/Koerpergewicht erlaubt\n\(Self.describe(outcome.days))")
        }
    }

    func testPersona09HomeGymDumbbellAndKettlebellTwoDays() {
        let s = Self.scenario(.hypertrophy, .intermediate, days: 2, shape: Self.dumbbellKettlebell)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(9, "Home-Gym, Kurzhantel und Kettlebell, 2 Tage", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 2)
            assertNoStretchOrUnavailableEquipment(outcome, profile: Self.dumbbellKettlebell.profile)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: [.dumbbell, .kettlebell, .bodyweight]),
                          "nur Kurzhantel/Kettlebell/Koerpergewicht erlaubt\n\(Self.describe(outcome.days))")
        }
    }

    func testPersona10GymMaximalStrengthFourDays() {
        let s = Self.scenario(.strength, .intermediate, days: 4, shape: Self.gymAssumption)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(10, "Gym, Maximalkraft, 4 Tage", [recommended, builder])
        assertSound(recommended, days: 4)
        assertSound(builder, days: 4)
        // Das Ziel steuert die Lastfuehrung, nicht nur die Auswahl: Kraft = niedrigere Wdh., laengere Pausen.
        // Haltezeit-Uebungen (Plank ...) tragen Sekunden statt Wdh. und bleiben ausser Betracht.
        func average(_ goal: TrainingGoal, _ keyPath: KeyPath<ExerciseSpec, Int>) -> Double {
            let plan = Self.builderOutcome(Self.scenario(goal, .intermediate, days: 4, shape: Self.gymAssumption))
            let values = Self.strengthExercises(plan.days)
                .filter { ExerciseLibraryData.byName[$0.name]?.isTimeBased != true }
                .map { Double($0[keyPath: keyPath]) }
            XCTAssertFalse(values.isEmpty, "\(goal.rawValue): keine Wdh.-Uebungen")
            return values.reduce(0, +) / Double(max(1, values.count))
        }
        XCTAssertLessThan(average(.strength, \.repsMax), average(.hypertrophy, \.repsMax))
        XCTAssertLessThan(average(.hypertrophy, \.repsMax), average(.weightLoss, \.repsMax))
        XCTAssertGreaterThan(average(.strength, \.restSeconds), average(.hypertrophy, \.restSeconds))
        XCTAssertGreaterThan(average(.hypertrophy, \.restSeconds), average(.weightLoss, \.restSeconds))
    }

    func testPersona11GymHybridFiveDays() {
        let s = Self.scenario(.hybrid, .intermediate, days: 5, shape: Self.gymAssumption, modality: .running)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(11, "Gym, Hybrid, 5 Tage", [recommended, builder])
        for outcome in [recommended, builder] {
            assertSound(outcome, days: 5)
            let cardio = outcome.days.filter { $0.exercises.contains(where: \.isCardio) }.count
            XCTAssertGreaterThanOrEqual(cardio, 1, "Hybrid braucht Ausdauer\n\(Self.describe(outcome.days))")
            XCTAssertGreaterThanOrEqual(outcome.days.count - cardio, 2, "Hybrid braucht Kraft\n\(Self.describe(outcome.days))")
        }
    }

    func testPersona12EnduranceRunningAndCyclingThreeDays() {
        let s = Self.scenario(.endurance, .intermediate, days: 3, shape: Self.gymAssumption, modality: .both)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(12, "Ausdauer, Laufen und Radfahren, 3 Tage", [recommended, builder])
        assertSound(recommended, days: 3)
        assertSound(builder, days: 3)
        XCTAssertEqual(builder.verdict, .pass, "3 Tage reichen fuer beide Disziplinen: \(builder.reason)")
        XCTAssertEqual(builder.days.filter { $0.enduranceSportKind == .running }.count, 2)
        XCTAssertEqual(builder.days.filter { $0.enduranceSportKind == .cycling }.count, 1)
    }

    func testPersona13BeginnerSevenDays() {
        let s = Self.scenario(.hypertrophy, .beginner, days: 7, shape: Self.gymAssumption)
        let recommended = Self.recommended(s)
        let builder = Self.builderOutcome(s)
        printPersona(13, "Anfaenger, 7 verfuegbare Tage", [recommended, builder])
        assertSound(recommended, days: 7)
        assertSound(builder, days: 7)
        // Kein Expertenplan fuer einen Starter: Templates ohne "beginner"-Tag sind ausgeschlossen.
        if !recommended.isBuilder {
            let id = String(recommended.path.dropFirst("template:".count))
            XCTAssertTrue(ProgramTemplates.all.first { $0.id == id }?.targetExperience.contains(.beginner) ?? false)
        }
    }

    func testPersona14ReturnerGymThreeDays() {
        let returner = Self.scenario(.hypertrophy, .beginner, days: 3, shape: Self.gymAssumption, track: .returner)
        let starter = Self.scenario(.hypertrophy, .beginner, days: 3, shape: Self.gymAssumption, track: .starter)
        let recommended = Self.recommended(returner)
        let returnerBuilder = Self.builderOutcome(returner)
        let starterBuilder = Self.builderOutcome(starter)
        printPersona(14, "Wiedereinsteiger, Gym, 3 Tage", [recommended, returnerBuilder])
        assertSound(recommended, days: 3)
        assertSound(returnerBuilder, days: 3)
        func weeklySets(_ outcome: Outcome) -> Int { Self.strengthExercises(outcome.days).map(\.sets).reduce(0, +) }
        func averageRir(_ outcome: Outcome) -> Float {
            let values = Self.strengthExercises(outcome.days).map(\.targetRir)
            return values.reduce(0, +) / Float(max(1, values.count))
        }
        XCTAssertLessThan(weeklySets(returnerBuilder), weeklySets(starterBuilder), "Wiedereinsteiger = weniger Wochenvolumen")
        XCTAssertGreaterThan(averageRir(returnerBuilder), averageRir(starterBuilder), "Wiedereinsteiger = mehr RIR-Puffer")
    }

    func testPersona15GymWeightLossTwoDaysFifteenMinutes() {
        let s = Self.scenario(.weightLoss, .beginner, days: 2, shape: Self.gymAssumption, minutes: 15)
        let builder = Self.builderOutcome(s)
        printPersona(15, "Gym, Abnehmen, 2 Tage, je 15 Minuten", [builder])
        assertSound(builder, days: 2)
        XCTAssertEqual(builder.sessionMinutes.count, 2, "beide Tage muessen bewertet sein: \(builder.sessionMinutes)")
        XCTAssertTrue(builder.sessionMinutes.allSatisfy { $0 <= 15 }, "jede Einheit muss in 15 Minuten passen: \(builder.sessionMinutes)")
        XCTAssertTrue(builder.sessionMinutes.allSatisfy { $0 >= 5 }, "15 Minuten duerfen nicht zu einer Alibi-Einheit werden: \(builder.sessionMinutes)")
    }

    // MARK: - 20-Minuten-Einheiten und Equipment-Randprofile (Abnahme-Nachbesserung Phase 4)

    func testTwentyMinuteSessionsFitTheBudgetAndStayMeaningful() {
        var outcomes: [Outcome] = []
        for goal in TrainingGoal.allCases where goal != .endurance {
            for days in 1...5 {
                var s = Self.scenario(goal, .intermediate, days: days, shape: Self.gymAssumption, minutes: 20)
                s.budgetGiven = true
                let builder = Self.builderOutcome(s)
                outcomes.append(builder)
                assertSound(builder, days: days)
                XCTAssertTrue(builder.sessionMinutes.allSatisfy { $0 <= 20 },
                              "\(s.label): jede Einheit muss in 20 Minuten passen: \(builder.sessionMinutes)")
                XCTAssertTrue(builder.sessionMinutes.allSatisfy { $0 >= 7 },
                              "\(s.label): 20 Minuten duerfen nicht zu einer Alibi-Einheit werden: \(builder.sessionMinutes)")
            }
        }
        report("20-Minuten-Einheiten (Gym, alle Ziele ausser Ausdauer, 1-5 Tage)", outcomes)
    }

    /// Randprofil-Hilfe: Plan fuer eine minimal ausgestattete Person - beide Pfade, Equipment-Kategorien
    /// auf die Ausstattung beschraenkt, nichts ausserhalb des bestaetigten Profils.
    @discardableResult
    private func assertEdgeProfile(
        _ number: Int, _ title: String, shape: Shape, allowed: Set<Equipment>, days: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) -> [Outcome] {
        let s = Self.scenario(.hypertrophy, .intermediate, days: days, shape: shape)
        let outcomes = [Self.recommended(s), Self.builderOutcome(s)]
        printPersona(number, title, outcomes, label: "RANDPROFIL")
        for outcome in outcomes {
            assertSound(outcome, days: days, file: file, line: line)
            assertNoStretchOrUnavailableEquipment(outcome, profile: shape.profile, file: file, line: line)
            XCTAssertTrue(Self.equipmentCategories(outcome.days).isSubset(of: allowed),
                          "\(shape.name): nur \(allowed) erlaubt\n\(Self.describe(outcome.days))", file: file, line: line)
            XCTAssertFalse(Self.strengthExercises(outcome.days).isEmpty,
                           "\(shape.name): ohne Arbeitssaetze ist es kein Trainingsplan\n\(Self.describe(outcome.days))", file: file, line: line)
        }
        return outcomes
    }

    func testEdgeProfileSingleDumbbellNeverNeedsAPair() {
        // Eine Kurzhantel (Anzahl 1): Uebungen mit `.item(.dumbbell, minimumCount: 2)` (41 im Katalog) sind
        // ausgeschlossen - `assertNoStretchOrUnavailableEquipment` prueft genau diese Anforderung je Uebung.
        for days in [1, 3, 5] {
            let outcomes = assertEdgeProfile(16, "Home-Gym, nur eine Kurzhantel, \(days) Tage", shape: Self.singleDumbbell,
                                             allowed: [.dumbbell, .bodyweight], days: days)
            XCTAssertTrue(
                Self.equipmentCategories(outcomes[1].days).contains(.dumbbell),
                "die eine Kurzhantel muss genutzt werden\n\(Self.describe(outcomes[1].days))"
            )
        }
    }

    func testEdgeProfileFlatBenchOnlyStaysBodyweight() {
        // Eine Flachbank allein ist kein Gewicht: nur Koerpergewicht, Bank-Uebungen sind erlaubt, alles andere nicht.
        for days in [2, 4] {
            assertEdgeProfile(17, "Home-Gym, nur Flachbank, \(days) Tage", shape: Self.flatBenchOnly, allowed: [.bodyweight], days: days)
        }
    }

    func testEdgeProfileKettlebellOnly() {
        for days in [2, 4] {
            let outcomes = assertEdgeProfile(18, "Home-Gym, nur Kettlebell, \(days) Tage", shape: Self.kettlebellOnly,
                                             allowed: [.kettlebell, .bodyweight], days: days)
            XCTAssertTrue(
                Self.equipmentCategories(outcomes[1].days).contains(.kettlebell),
                "die Kettlebell muss genutzt werden\n\(Self.describe(outcomes[1].days))"
            )
        }
    }

    // MARK: - Eigenpruefung der Katalog-Pfad-Analyse und der Onboarding-Vorbelegung

    func testTemplateAnalysisFlagsEveryDefectKindOnADeliberatelyBrokenPlan() throws {
        var profile = UserEquipmentProfile()
        profile.availability[.dumbbell] = .available
        profile.confirmRemainingAsUnavailable()
        let bands = BaselineBands.conservative
        // Eine Uebung, deren Mindest-Band das konservative Baseline-Profil nicht erfuellt.
        let blocked = try XCTUnwrap(ExerciseLibraryData.all.first { spec in
            guard !spec.isCardio, !spec.isDeactivated, let minBand = spec.effectiveBaselineMinBand else { return false }
            return !bands.band(for: spec.primaryMuscle).meetsMinimum(minBand)
        }, "der Katalog braucht mindestens eine Uebung oberhalb des konservativen Bands")
        let days = [
            DaySpec(name: "kaputt", type: .fullBody, sequenceIndex: 1, exercises: [
                ExerciseSpec(name: "Bankdrücken", sets: 3, repsMin: 5, repsMax: 5, restSeconds: 90),              // Langhantel: Equipment verletzt
                ExerciseSpec(name: "Bankdrücken", sets: 3, repsMin: 5, repsMax: 5, restSeconds: 90),              // doppelt
                ExerciseSpec(name: "Gibt es nicht", sets: 3, repsMin: 8, repsMax: 12),                            // unbekannt
                ExerciseSpec(name: "Bankdrücken (KH)", sets: 9, repsMin: 8, repsMax: 40, restSeconds: 5, targetRir: 7), // Saetze/Wdh./Pause/RIR
                ExerciseSpec(name: "Plank", sets: 3, repsMin: 5, repsMax: 8),                                     // Haltezeit
                ExerciseSpec(name: "Oberschenkel-Dehnung", sets: 3, repsMin: 8, repsMax: 12),                     // Dehnung als Arbeitssatz
                ExerciseSpec(name: blocked.name, sets: 3, repsMin: 8, repsMax: 12)                                // Baseline-Band
            ]),
            DaySpec(name: "leer", type: .fullBody, sequenceIndex: 2, exercises: [])
        ]
        let selection = ResolvedPlanSelection(
            templateID: "synthetic", variantProfile: nil, days: days, equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test", equipmentSnapshot: profile
        )
        let report = PlanQualityAnalyzer.analyze(resolved: selection, requestedDays: 3, profile: profile, bands: bands)
        let codes = Set(report.issues.map(\.code))
        for expected in [
            "dayCountMismatch", "duplicateInDay", "unknownExercise", "emptyDay", "equipmentUnavailable", "holdOutOfRange",
            "stretchAsWorkingSet", "bandViolation", "repsOutOfRange", "restOutOfRange", "rirOutOfRange", "setsOutOfRange"
        ] {
            XCTAssertTrue(codes.contains(expected), "\(expected) nicht erkannt: \(codes.sorted())")
        }
        XCTAssertEqual(report.verdict, .fail)
    }

    func testTemplateAnalysisIgnoresWarmupCooldownPairsAndTimeFormatDays() {
        let warmup = ExerciseSpec(name: "Easy Run", sets: 1, repsMin: 1, repsMax: 1, restSeconds: 0, targetRir: 0, isCardio: true, targetDurationMinutes: 5, role: .warmup)
        let cooldown = ExerciseSpec(name: "Easy Run", sets: 1, repsMin: 1, repsMax: 1, restSeconds: 0, targetRir: 0, isCardio: true, targetDurationMinutes: 5, role: .cooldown)
        let days = [
            DaySpec(name: "Lauf", type: .cardio, sequenceIndex: 1, exercises: [warmup, cooldown]),
            DaySpec(name: "EMOM", type: .fullBody, sequenceIndex: 2, exercises: [
                ExerciseSpec(name: "Kettlebell Swing", sets: 10, repsMin: 2, repsMax: 2),
                ExerciseSpec(name: "Kettlebell Swing", sets: 10, repsMin: 2, repsMax: 2)
            ], timeFormat: .emom, timeCapMinutes: 10)
        ]
        let selection = ResolvedPlanSelection(
            templateID: "synthetic", variantProfile: nil, days: days, equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test",
            equipmentSnapshot: .gymFull
        )
        let report = PlanQualityAnalyzer.analyze(resolved: selection, requestedDays: 2, profile: .gymFull, bands: .conservative)
        XCTAssertTrue(report.issues.isEmpty, "\(report.summary)")
    }

    func testBodyweightMasteryHiitBurpeesKeepTheirAuthoredRepPrescription() throws {
        // Regression: "Burpees 3 x 8-12" wurde als "8-12 Sek." angezeigt, weil die Einheit nur am
        // Katalognamen hing (Burpees sind im Katalog zeitbasiert). Die Vorlage schreibt Wiederholungen vor:
        // Die Einheit steht jetzt an der Vorgabe (`ExerciseSpec.isTimeBased`), die Zahlen bleiben die der
        // Vorlage - und der Katalog-Standard wird NICHT pauschal umgestellt.
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.id == "bodyweight_mastery" })
        let burpees = template.days.flatMap(\.exercises).filter { $0.name == "Burpees" }
        XCTAssertFalse(burpees.isEmpty)
        XCTAssertTrue(ExerciseLibraryData.byName["Burpees"]?.isTimeBased ?? false, "Katalog-Standard bleibt zeitbasiert")
        for spec in burpees {
            XCTAssertFalse(spec.isTimeBased, "diese Vorgabe sind Wiederholungen: \(spec.repsMin)-\(spec.repsMax)")
            XCTAssertEqual(spec.repsMin, 8)
            XCTAssertEqual(spec.repsMax, 12)
        }
    }

    func testAnalyzerReadsTheUnitFromThePrescriptionNotFromTheCatalogName() {
        func holdIssue(for spec: ExerciseSpec) -> Bool {
            let days = [DaySpec(name: "HIIT", type: .fullBody, sequenceIndex: 1, exercises: [spec])]
            let selection = ResolvedPlanSelection(
                templateID: "synthetic", variantProfile: nil, days: days, equipmentStatus: .available,
                appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test",
                equipmentSnapshot: .gymFull
            )
            let report = PlanQualityAnalyzer.analyze(resolved: selection, requestedDays: 1, profile: .gymFull, bands: .conservative)
            return report.issues.contains { $0.code == "holdOutOfRange" }
        }
        XCTAssertFalse(holdIssue(for: ExerciseSpec(name: "Burpees", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 90, isTimeBased: false)),
                       "8-12 Wiederholungen sind keine zu kurze Haltezeit")
        XCTAssertTrue(holdIssue(for: ExerciseSpec(name: "Burpees", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 90)),
                      "ohne explizite Einheit gilt der zeitbasierte Katalog-Standard: 8-12 Sekunden sind zu kurz")
    }

    func testTemplateAnalysisTreatsABaselineEmptiedDayAsVisibleConflictNotAGeneratorFailure() {
        let days = [DaySpec(name: "Push", type: .push, sequenceIndex: 1, exercises: [])]
        let selection = ResolvedPlanSelection(
            templateID: "synthetic", variantProfile: nil, days: days, equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test",
            equipmentSnapshot: UserEquipmentProfile(),
            baselineConflicts: [BaselineConflict(dayName: "Push", exerciseName: "x", isCritical: true)]
        )
        let report = PlanQualityAnalyzer.analyze(resolved: selection, requestedDays: 1, profile: UserEquipmentProfile(), bands: .conservative)
        XCTAssertFalse(report.issues.contains { $0.code == "emptyDay" })
        XCTAssertTrue(report.limitations.contains { $0.code == "baselineEmptiesDay" })
    }

    func testCardioAnalysisFlagsMissingDaysAndWrongSport() {
        let input = PlanGeneratorInput(
            selections: [
                PlanGeneratorTypeSelection(kind: .running, daysPerWeek: 2, sessionDurationMinutes: 30, experience: .beginner),
                PlanGeneratorTypeSelection(kind: .cycling, daysPerWeek: 1, sessionDurationMinutes: 30, experience: .beginner)
            ],
            equipmentPreferences: [.bodyweight], usesFixedWeekdays: false, trainingGoal: .endurance
        )
        let good = PlanGenerator.generate(from: input)
        XCTAssertEqual(PlanQualityAnalyzer.analyze(good, input: input).verdict, .pass)

        let broken = PlanGenerator.Result(
            days: Array(good.days.dropLast()) + [
                .init(spec: DaySpec(name: "Lauf ohne Ziel", type: .cardio, sequenceIndex: 9, exercises: [
                    ExerciseSpec(name: "Easy Run", sets: 1, repsMin: 0, repsMax: 0, isCardio: true, enduranceSportKind: .running)
                ], enduranceSportKind: .running), loadLevel: .medium)
            ],
            explanationKey: nil
        )
        let codes = Set(PlanQualityAnalyzer.analyze(broken, input: input).issues.map(\.code))
        XCTAssertTrue(codes.contains("cardioDayCountMismatch"), "\(codes)")
        XCTAssertTrue(codes.contains("cardioWithoutTarget"), "\(codes)")
    }

    func testGymAssumptionSeedsTheBuilderWithEveryEquipmentCategory() {
        let context = EquipmentPlanningResolver.resolve(environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false)
        XCTAssertEqual(context.builderEquipmentPreferences, Set(Equipment.allCases))
        // Vorher: Legacy-Projektion nur bei bestaetigter Erfassung -> leer -> reiner Koerpergewichtsplan.
        XCTAssertEqual(GoalDrivenPlanSelectionBuilder.preferredStrengthKinds(from: []), [.bodyweight])
        let confirmedHome = EquipmentPlanningResolver.resolve(
            environment: .homeGym, individualProfile: Self.dumbbellsOnly.profile, confirmedComplete: true
        )
        XCTAssertEqual(confirmedHome.builderEquipmentPreferences, [.bodyweight, .dumbbell])
        let none = EquipmentPlanningResolver.resolve(environment: .noEquipment, individualProfile: Self.noEquipment.profile, confirmedComplete: true)
        XCTAssertEqual(none.builderEquipmentPreferences, [.bodyweight])
    }

    func testOnboardingEmbedsTheBuilderWithTheEffectiveEquipmentNotTheRawLegacyProjection() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/DeltiqUI/OnboardingView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(
            source.contains("equipmentPreferences: equipmentPlanningContext.builderEquipmentPreferences,"),
            "der eingebettete PlanBuilderView muss aus dem effektiven Planungskontext vorbelegt werden"
        )
        guard let range = source.range(of: "PlanBuilderView(initialInput: PlanGeneratorInput(") else {
            return XCTFail("eingebetteter PlanBuilderView nicht gefunden")
        }
        let snippet = String(source[range.lowerBound...].prefix(260))
        XCTAssertFalse(snippet.contains("derivedLegacyEquipment"), "Builder darf nicht aus der rohen Legacy-Projektion starten")
    }
}
