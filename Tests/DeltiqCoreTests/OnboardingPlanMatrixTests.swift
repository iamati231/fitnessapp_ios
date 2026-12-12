import XCTest
@testable import DeltiqCore

/// Phase 4 (Issue #311): vollstaendige Testmatrix ueber die REALE Onboarding-Pipeline
/// (Antworten -> `OnboardingPlanRequest` -> `OnboardingPlanRecommender` -> `PlanMatchmaker` ->
/// `PlanSelectionResolver` + Baseline-Substitution bzw. `WeeklyLoadPolicy` ->
/// `GoalDrivenPlanSelectionBuilder` -> `PlanGenerator`) samt inhaltlicher Bewertung durch
/// `PlanQualityAnalyzer`. Ein Test ist hier nie allein deshalb gruen, weil die richtige
/// Tagesanzahl herauskam: Equipment, Baseline-Band, Uebungs-/Satz-Sanity, Abdeckung und
/// Zeitbudget gehen in jedes Urteil ein.
///
/// Urteile je Kombination: PASS, CONFLICT (Katalog/Zeit/unbestaetigtes Equipment verhindern
/// ein besseres Ergebnis, der Nutzer sieht es) oder FAIL (die App haette es besser machen
/// koennen). Nur FAIL laesst einen Test scheitern; alle Urteile samt Begruendung landen im
/// CI-Log (Grundlage des Abschlussberichts).
///
/// P0 Onboarding-Planempfehlung: der EMPFOHLENE Pfad (`recommended`) ruft EXAKT dieselbe Funktion
/// wie `OnboardingView` (`OnboardingPlanRecommender.recommend`) - Vorlage, sonst generierter Plan,
/// sonst sichtbarer Konflikt. Es gibt hier keinen testeigenen Generator-Rueckfall mehr (frueher
/// `templateOutcome ?? builderOutcome`, den die echte App nicht hatte: 38 von 70 Kombinationen aus
/// Ziel x Tage x Anfaenger/Wiedereinsteiger endeten dort ohne Plan, die Matrix war trotzdem gruen).
/// Nur `builderOutcome` bildet den eigenstaendigen Plan-Builder ab (`PlanBuilderView.currentInput`).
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
    /// Gym-Standardannahme OHNE abgeschlossene Erfassung, aber mit ausdruecklich ausgeschlossenem Kabelzug und
    /// Maschinen (z.B. "dieses Geraet nicht mehr einplanen"): "Individuell ausgeschlossene Geraete haben immer Vorrang".
    static let gymWithExclusions: Shape = {
        var profile = UserEquipmentProfile()
        profile.availability[.cableStation] = .unavailable
        profile.availability[.machineStation] = .unavailable
        return Shape(name: "Gym (Standardannahme, ohne Kabelzug/Maschinen)", environment: .gym, profile: profile, confirmed: false)
    }()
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
        gymAssumption, gymWithExclusions, machinesOnly, cableOnly, homeGym, bandsOnly, barbellNoRack,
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
        /// Der Nutzer hat in der Frequenz-Abfrage die Hoechstzahl harter Tage statt der Empfehlung bestaetigt.
        var useMaximumTrainingDays = false

        var label: String {
            "\(goal.rawValue)/\(shape.name)/\(level.rawValue)/\(track.rawValue)/\(days)d/\(minutes)min\(budgetGiven ? "(Vorgabe)" : "")/\(bandName)"
                + (modality.map { "/\($0.rawValue)" } ?? "") + (useMaximumTrainingDays ? "/hoechstzahl" : "")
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
        /// Wochen-Abdeckung laut `PlanQualityReport`: direkte Last, NUR indirekte Last, Grundmuster.
        var directMuscles: Set<MuscleGroup> = []
        var indirectMuscles: Set<MuscleGroup> = []
        var patterns: Set<PlanMovementPattern> = []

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

        /// Woher der Plan kommt: kuratierte Vorlage, aus den Antworten erzeugter Plan, sichtbarer Konflikt
        /// (kein Plan) oder der eigenstaendige Plan-Builder.
        enum Kind: String { case template, generated, conflict, builder }
        var kind: Kind {
            if path.hasPrefix("template:") { return .template }
            if path == "generated" { return .generated }
            if path.hasPrefix("conflict:") { return .conflict }
            return .builder
        }
        /// "Aktive Erholung"-Tage (`ActiveRecoveryDay`) - die uebrigen Tage sind harte Trainingstage.
        var recoveryDayCount: Int { days.filter(ActiveRecoveryDay.isRecoveryDay).count }
        var trainingDayCount: Int { days.count - recoveryDayCount }
    }

    static func context(_ s: Scenario) -> EquipmentPlanningContext {
        EquipmentPlanningResolver.resolve(
            environment: s.shape.environment, individualProfile: s.shape.profile, confirmedComplete: s.shape.confirmed
        )
    }

    /// Die Eingabe der produktiven Empfehlung - dieselbe Struktur, die `OnboardingView.planRequest` aus dem
    /// Onboarding-Zustand baut: Matcher-Legacy-Projektion nur bei bestaetigter Erfassung, Planungskontext immer
    /// der effektive, Einheitsdauer nur bei ausdruecklicher Vorgabe.
    static func request(_ s: Scenario, _ context: EquipmentPlanningContext) -> OnboardingPlanRequest {
        OnboardingPlanRequest(
            goal: s.goal, track: s.track, days: s.days, environment: s.shape.environment,
            equipmentContext: context,
            confirmedLegacyEquipment: s.shape.confirmed ? s.shape.profile.legacyEquipmentPreferences : [],
            enduranceModality: s.modality, sessionMinutes: s.budgetGiven ? s.minutes : nil,
            baselineBands: s.bands, useMaximumTrainingDays: s.useMaximumTrainingDays
        )
    }

    private static func rankedTemplates(_ s: Scenario, _ context: EquipmentPlanningContext) -> [ProgramTemplate] {
        OnboardingPlanRecommender.rankedTemplates(for: request(s, context)).templates
    }

    /// Loest ein Template wie die Vorschau auf (Equipment-Aufloesung, Baseline-Substitution, Wiedereinsteiger- und
    /// Baseline-Dosierung).
    private static func resolvedOutcome(_ template: ProgramTemplate, _ s: Scenario, _ context: EquipmentPlanningContext) -> Outcome {
        let resolved = PlanSelectionResolver.resolve(
            template: template, profile: context.effectiveProfile,
            context: SubstitutionContext(goal: s.goal, experienceTrack: s.track)
        ).withBaselineSubstitution(bands: s.bands).withReturnerDosing(for: s.track, bands: s.bands)
        let report = PlanQualityAnalyzer.analyze(
            resolved: resolved, requestedDays: request(s, context).matchingDays, profile: context.effectiveProfile, bands: s.bands,
            sessionBudgetMinutes: s.budgetGiven ? s.minutes : nil, goal: s.goal
        )
        return Outcome(
            scenario: s, path: "template:" + template.id, issues: report.issues,
            limitations: report.limitations, days: resolved.days, sessionMinutes: report.estimatedSessionMinutes,
            directMuscles: report.coveredMajorMuscles, indirectMuscles: report.indirectMajorMuscles,
            patterns: report.coveredPatterns
        )
    }

    /// Top-Vorlage des Matchmakers (das, was "Fertig" bei einer Vorlagen-Empfehlung ohne eigene Auswahl uebernimmt) -
    /// `nil` heisst: der Katalog hat keine passende Vorlage; die App erzeugt dann einen Plan aus den Antworten
    /// (`OnboardingPlanRecommender.generate`), siehe `recommended`.
    static func templateOutcome(_ s: Scenario) -> Outcome? {
        let context = context(s)
        return rankedTemplates(s, context).first.map { resolvedOutcome($0, s, context) }
    }

    /// ALLE Plaene, die der Nutzer in der Vorschau waehlen koennte (nicht nur der erste).
    static func offeredOutcomes(_ s: Scenario) -> [Outcome] {
        let context = context(s)
        return rankedTemplates(s, context).map { resolvedOutcome($0, s, context) }
    }

    /// Ein aus den Antworten erzeugter Plan (`OnboardingPlanRecommendation.generated`) - bewertet gegen GENAU die
    /// Eingabe, mit der er erzeugt wurde.
    private static func generatedOutcome(_ generated: GeneratedPlanRecommendation, _ s: Scenario) -> Outcome {
        let report = PlanQualityAnalyzer.analyze(generated.result, input: generated.input)
        return Outcome(
            scenario: s, path: "generated", issues: report.issues, limitations: report.limitations,
            days: generated.result.days.map(\.spec), sessionMinutes: report.estimatedSessionMinutes,
            directMuscles: report.coveredMajorMuscles, indirectMuscles: report.indirectMajorMuscles,
            patterns: report.coveredPatterns
        )
    }

    /// Ein sichtbarer Konflikt statt eines Plans: die Onboarding-Karte nennt den Grund und bietet die Aufloesungen an
    /// (`OnboardingView.planConflictSection`). Als Befund gefuehrt, den `PlanConflictSurface` kennt - ein Konflikt ohne
    /// Oberflaeche waere ein FAIL (`invisibleConflicts`).
    private static func conflictOutcome(_ conflict: OnboardingPlanConflict, _ s: Scenario) -> Outcome {
        let name: String
        let finding: PlanQualityReport.Finding
        switch conflict {
        case let .tooFewDays(distribution):
            name = "tooFewDays"
            finding = .init(
                code: "distributionConflict",
                detail: "\(distribution.requiredDays) Tage noetig, \(distribution.availableDays) gewaehlt"
            )
        case .noExercises:
            name = "noExercises"
            finding = .init(code: "emptyPool", detail: "kein Plan aus diesen Antworten")
        }
        return Outcome(scenario: s, path: "conflict:" + name, issues: [], limitations: [finding], days: [])
    }

    /// Der eingebettete Builder (`PlanBuilderView.currentInput`, Ziel-Pfad) - inklusive der Wochenlast-Regel
    /// (`WeeklyLoadPolicy`: harte Tage gedeckelt, uebrige Tage "Aktive Erholung").
    static func builderOutcome(_ s: Scenario) -> Outcome {
        let context = context(s)
        let preferences = context.builderEquipmentPreferences
        let shape = WeeklyLoadPolicy.shape(
            goal: s.goal, enduranceModality: s.modality, totalDaysPerWeek: s.days,
            sessionDurationMinutes: s.minutes, experience: s.level.asDifficultyLevel,
            equipmentPreferences: preferences, track: s.track, useMaximumTrainingDays: s.useMaximumTrainingDays
        )
        let input = PlanGeneratorInput(
            selections: shape.selections, equipmentPreferences: preferences, usesFixedWeekdays: false,
            trainingGoal: s.goal, baselineBands: s.bands, equipmentProfile: context.effectiveProfile,
            experienceTrack: s.track, activeRecoveryDays: shape.activeRecoveryDays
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
            days: result.days.map(\.spec), sessionMinutes: report.estimatedSessionMinutes,
            directMuscles: report.coveredMajorMuscles, indirectMuscles: report.indirectMajorMuscles,
            patterns: report.coveredPatterns
        )
    }

    /// Die Empfehlung, die das Onboarding dem Nutzer zeigt - EXAKT `OnboardingPlanRecommender.recommend`, dieselbe
    /// Funktion wie in `OnboardingView`: passende Vorlage, sonst ein aus den Antworten erzeugter Plan, sonst ein
    /// sichtbarer Konflikt. Kein testeigener Rueckfall (frueher `templateOutcome ?? builderOutcome`).
    static func recommended(_ s: Scenario) -> Outcome {
        let context = context(s)
        switch OnboardingPlanRecommender.recommend(request(s, context)) {
        case let .template(ranked):
            guard let top = ranked.templates.first else {
                XCTFail("\(s.label): .template ohne Vorlage")
                return conflictOutcome(.noExercises, s)
            }
            return resolvedOutcome(top, s, context)
        case let .generated(generated):
            return generatedOutcome(generated, s)
        case let .conflict(conflict):
            return conflictOutcome(conflict, s)
        }
    }

    // MARK: - CONFLICT-Ursachen (Review PR #317)

    /// Equipment-Luecken, die KEINE physische Grenze sind: der Datensatz kennt eine passende Uebung, ihr GIF ist
    /// aber noch nicht gebuendelt (Produktentscheidung Issue #314: keine neuen GIF-Binaerdateien vor der
    /// Rechteklaerung; `exercise_remediation_decisions.json` -> `phase4_equipment_gap_horizontal_pull`).
    /// Schluessel: `<Profil>|<Gegenstand>`. Ein Eintrag, dessen Luecke der Katalog inzwischen schliesst, laesst
    /// `testPendingCatalogGapsAreStillGaps` scheitern - die Liste kann nur kleiner werden.
    static let pendingCatalogGaps: [String: String] = [
        "Home-Gym nur Baender|pattern.horizontalPull":
            "Band-Rudern: Datensatz 3144 (resistance band seated straight back row) / 0988 (band one arm standing low row)",
    ]

    static func pendingGapKey(_ shape: Shape, _ subject: PlanCoverageNotice.Subject) -> String {
        "\(shape.name)|\(subject.key)"
    }

    /// Warum ein Befund (CONFLICT) besteht - in der Reihenfolge der Handlungsrelevanz: eine VERMEIDBARE
    /// Vorlagenluecke liesse sich durch eine bessere Vorlage beheben, die uebrigen Ursachen nicht.
    enum Cause: String, CaseIterable {
        case avoidableTemplateGap = "vermeidbare Vorlagenluecke"
        case evaluationError = "Bewertungsfehler"
        case time = "Zeitbudget"
        case baseline = "Baseline"
        case experienceLevel = "Erfahrungsstufe der Katalog-Uebung"
        case catalogGapPendingGif = "Katalog-Luecke (GIF ausstehend, #314)"
        case equipmentLimit = "unvermeidbare Equipment-Grenze"
        case unconfirmedEquipment = "Equipment unbestaetigt"
        case distribution = "Tagesverteilung"
    }

    /// Ordnet Befunde ihrer tatsaechlichen Ursache zu. Eine Abdeckungs-Luecke ist
    /// - eine VERMEIDBARE Vorlagenluecke, wenn der Katalog fuer Equipment, Stufe und Baseline eine passende
    ///   Kraftuebung hat (die Vorlage nutzt sie nur nicht),
    /// - eine Baseline-Folge, wenn erst die Baseline-Einstufung die einzige Kraftuebung entfernt,
    /// - eine Folge der Erfahrungsstufe, wenn der Katalog die Uebung hat, sie aber hoeher einstuft,
    /// - eine Katalog-Luecke (GIF ausstehend), wenn der Datensatz eine passende Uebung kennt, deren GIF noch
    ///   nicht gebuendelt ist (`pendingCatalogGaps`, Issue #314),
    /// - eine unvermeidbare Equipment-Grenze, wenn es auch ohne Baseline keine gibt.
    /// Ein Befund, den der Analyzer widerspruechlich meldet (Pool-Luecke trotz Uebung im Pool), ist ein
    /// Bewertungsfehler.
    final class CauseClassifier {
        private typealias PoolCoverage = (muscles: Set<MuscleGroup>, patterns: Set<PlanMovementPattern>)
        private var cache: [String: PoolCoverage] = [:]
        private static let unrestricted = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high)

        /// Was der Builder-Pool dieses Szenarios an Kraftuebungen hergibt (ohne Cardio, Dehnung, Konditionierung).
        private func poolCoverage(_ s: Scenario, relaxedBaseline: Bool, anyExperience: Bool = false) -> PoolCoverage {
            let key = [s.goal.rawValue, s.level.rawValue, s.shape.name, s.bandName, String(s.days),
                       relaxedBaseline ? "frei" : "strikt", anyExperience ? "alleStufen" : "stufe"]
                .joined(separator: "|")
            if let cached = cache[key] { return cached }
            let context = OnboardingPlanMatrixTests.context(s)
            // Ein Ausdauer-Szenario hat im Builder KEINE Kraft-Selection (nur Cardio) - eine Vorlage mit Ausdauer-Ziel
            // (hybrid_balanced) wird aber trotzdem nach ihren Kraft-Tagen bewertet. Ob der Katalog dafuer eine Uebung
            // hat, zeigt der Kraft-Pool derselben Ausstattung; ohne ihn wuerde jede solche Luecke als "unvermeidbare
            // Equipment-Grenze" gelten.
            let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
                goal: s.goal == .endurance ? .functional : s.goal, enduranceModality: s.modality, totalDaysPerWeek: s.days,
                sessionDurationMinutes: s.minutes, experience: anyExperience ? .advanced : s.level.asDifficultyLevel,
                equipmentPreferences: context.builderEquipmentPreferences
            ).filter { !$0.kind.isCardio }
            let bands = relaxedBaseline ? Self.unrestricted : s.bands
            let pool = selections.flatMap {
                PlanGenerator.strengthPool(for: $0, baselineBands: bands, equipmentProfile: context.effectiveProfile)
            }.filter(PlanMuscleCoverage.isStrengthStimulus)
            let coverage: PoolCoverage = (Set(pool.map(\.primaryMuscle)), Set(pool.map(\.planPattern)))
            cache[key] = coverage
            return coverage
        }

        private func covers(_ subject: PlanCoverageNotice.Subject, _ coverage: PoolCoverage) -> Bool {
            switch subject {
            case let .muscle(muscle): return coverage.muscles.contains(muscle)
            case let .pattern(pattern): return coverage.patterns.contains(pattern)
            }
        }

        func cause(of finding: PlanQualityReport.Finding, in outcome: Outcome) -> Cause {
            switch finding.code {
            case "timeTooShortForMuscle", "timeTooShortForPattern": return .time
            case "baselineEmptiesDay", "baselineConflict": return .baseline
            case "equipmentUnknown": return .unconfirmedEquipment
            case "distributionConflict": return .distribution
            case "emptyPool": return .equipmentLimit
            case "poolLacksMuscle", "poolLacksPattern", "templateLacksMuscle", "templateIndirectOnlyMuscle", "templateLacksPattern":
                guard let subject = finding.subject else { return .evaluationError }
                if covers(subject, poolCoverage(outcome.scenario, relaxedBaseline: false)) {
                    return finding.code.hasPrefix("template") ? .avoidableTemplateGap : .evaluationError
                }
                if covers(subject, poolCoverage(outcome.scenario, relaxedBaseline: true)) { return .baseline }
                if covers(subject, poolCoverage(outcome.scenario, relaxedBaseline: true, anyExperience: true)) { return .experienceLevel }
                return OnboardingPlanMatrixTests.pendingCatalogGaps[OnboardingPlanMatrixTests.pendingGapKey(outcome.scenario.shape, subject)] != nil
                    ? .catalogGapPendingGif : .equipmentLimit
            default:
                return .evaluationError
            }
        }

        /// Die handlungsrelevanteste Ursache einer Kombination (Reihenfolge von `Cause.allCases`).
        func primaryCause(of outcome: Outcome) -> Cause? {
            outcome.limitations.map { cause(of: $0, in: outcome) }
                .min { (Cause.allCases.firstIndex(of: $0) ?? 0) < (Cause.allCases.firstIndex(of: $1) ?? 0) }
        }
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
        func count(_ kind: Outcome.Kind) -> Int { outcomes.filter { $0.kind == kind }.count }
        var lines = [
            "=== \(title): \(outcomes.count) Kombinationen -> PASS \(pass), CONFLICT \(conflict), FAIL \(fail) "
                + "(Vorlage \(count(.template)), generierter Plan \(count(.generated)), "
                + "Konflikt ohne Plan \(count(.conflict)), Builder-Pfad \(count(.builder)))"
        ]
        lines.append("    LIMIT-Codes: " + codeCounts(outcomes.map { $0.limitations.map(\.code) }))
        lines.append("    FAIL-Codes:  " + codeCounts(outcomes.map { $0.allIssues.map(\.code) }))
        // CONFLICT ist KEINE erfolgreiche Abdeckung, solange der Nutzer ihn nicht sieht: hier steht, WO er ihn sieht.
        lines.append("    sichtbar ueber: " + codeCounts(outcomes.map { $0.limitations.map { $0.userSurface?.rawValue ?? "UNSICHTBAR" } }))
        lines.append("    CONFLICT-Gegenstand: " + codeCounts(outcomes.map { outcome in
            outcome.limitations.compactMap { finding in finding.subject.map { finding.code + "[" + $0.key + "]" } }
        }))
        // Review PR #317: WARUM besteht der CONFLICT - nur eine vermeidbare Vorlagenluecke oder ein Bewertungsfehler
        // waere durch die App behebbar, Zeit/Baseline/Equipment-Grenze nicht.
        let classifier = CauseClassifier()
        lines.append("    CONFLICT-Ursachen (Befunde): " + codeCounts(outcomes.map { outcome in
            outcome.limitations.map { classifier.cause(of: $0, in: outcome).rawValue }
        }))
        lines.append("    CONFLICT-Hauptursache je Kombination: " + codeCounts(outcomes.filter { $0.verdict == .conflict }.map { outcome in
            classifier.primaryCause(of: outcome).map { [$0.rawValue] } ?? []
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
                let role = exercise.role == .workingSet ? "" : " {\(exercise.role.rawValue)}"
                if exercise.isCardio {
                    let target = exercise.targetDurationMinutes.map { "\($0) min" }
                        ?? exercise.targetDistanceKm.map { "\($0) km" } ?? "-"
                    return "\(exercise.name) [\(target)]\(role)"
                }
                let unit = exercise.isTimeBased ? " Sek." : " Wdh."
                return "\(exercise.name) \(exercise.sets)x\(exercise.repsMin)-\(exercise.repsMax)\(unit) @\(exercise.restSeconds)s RIR\(exercise.targetRir)\(role)"
            }
            // Dieselbe Schaetzung wie Generator/Analyzer/Matchmaker (`PlanTimeEstimate`); nil = nicht verlaesslich schaetzbar.
            let duration = PlanTimeEstimate.seconds(of: day).map { "~\(Int((Double($0) / 60).rounded())) Min." } ?? "Dauer nicht schaetzbar"
            let format = day.timeFormat.map { " \($0.rawValue)" } ?? ""
            return "    \(day.sequenceIndex). \(day.name)\(format) [\(duration)]: " + items.joined(separator: "; ")
        }.joined(separator: "\n")
    }

    static func names<T: RawRepresentable>(_ values: Set<T>) -> String where T.RawValue == String {
        "[" + values.map(\.rawValue).sorted().joined(separator: ",") + "]"
    }

    private func printPersona(_ number: Int, _ title: String, _ outcomes: [Outcome], label: String = "PERSONA") {
        print("=== \(label) \(number): \(title)")
        for outcome in outcomes {
            print("  [\(outcome.verdict.rawValue)] \(outcome.path) \(outcome.reason)")
            print("    Abdeckung: direkt \(Self.names(outcome.directMuscles)), nur indirekt \(Self.names(outcome.indirectMuscles)), "
                  + "Muster \(Self.names(outcome.patterns)), Dauer je Krafttag (Min.) \(outcome.sessionMinutes)")
            let classifier = CauseClassifier()
            if !outcome.limitations.isEmpty {
                print("    CONFLICT-Ursachen: " + outcome.limitations.map { "\($0.code)=\(classifier.cause(of: $0, in: outcome).rawValue)" }.joined(separator: ", "))
            }
            // Was der Nutzer dazu sieht: Hinweis-Gegenstaende (`PlanCoverageNotice`) und Oberflaechen.
            let notices = PlanCoverageNotice.notices(from: outcome.limitations)
            if !notices.isEmpty {
                print("    Hinweise fuer den Nutzer: " + notices.map { $0.id }.joined(separator: ", "))
            }
            print(Self.describe(outcome.days))
        }
    }

    // MARK: - Plan-Hilfen

    /// Arbeitssaetze der harten Krafttage. "Aktive Erholung" (`ActiveRecoveryDay`, P0 Wochenlast-Regel) ist kein
    /// Krafttag: seine drei Leicht-Uebungen zaehlen weder als Arbeitssaetze noch als Abdeckung.
    static func strengthExercises(_ days: [DaySpec]) -> [ExerciseSpec] {
        days.filter { $0.timeFormat == nil && !ActiveRecoveryDay.isRecoveryDay($0) }
            .flatMap(\.exercises).filter { !$0.isCardio && $0.role == .workingSet }
    }

    /// Genau EIN Krafttag, und die Restzeit reicht nicht fuer eine weitere typische Uebung dieses Plans
    /// (mittlere Dauer seiner Arbeitsuebungen, `PlanTimeEstimate`): der Tag ist voll.
    private static func isFullSingleStrengthDay(_ outcome: Outcome, minutes: Int) -> Bool {
        let strengthDays = outcome.days.filter { $0.timeFormat == nil && !strengthExercises([$0]).isEmpty }
        let exercises = strengthExercises(outcome.days)
        guard strengthDays.count == 1, !exercises.isEmpty else { return false }
        let used = exercises.reduce(0) { $0 + PlanTimeEstimate.strengthSeconds(of: $1) }
        return minutes * 60 - used < used / exercises.count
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
                resolved: resolved, requestedDays: template.daysPerWeek, profile: profile, bands: bands,
                goal: template.targetGoals.first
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
        report("Erweiterung: 14 Equipment-Profile x 6 Dauern", outcomes)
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
        for outcome in outcomes where (outcome.isBuilder || outcome.kind == .generated)
            && !outcome.limitations.contains(where: { $0.code == "distributionConflict" }) {
            guard let modality = outcome.scenario.modality else { continue }
            let kinds = Set(outcome.days.compactMap(\.enduranceSportKind))
            XCTAssertTrue(
                Set(modality.trainingTypeKinds).isSubset(of: kinds),
                "\(outcome.scenario.label): Disziplin fehlt ohne gemeldeten Konflikt\n\(Self.describe(outcome.days))"
            )
        }
    }

    // MARK: - Gezielte Qualitaetsassertions (Review PR #317)

    /// "Kein FAIL" reicht nicht: ein gewoehnliches Gym-Profil mit ausreichend Zeit darf keine VERMEIDBARE
    /// Abdeckungsluecke haben, die nur als CONFLICT hingenommen wird. Dieser Test prueft den Builder-Pfad
    /// gezielt und sammelt ALLE Verstoesse in einer Meldung.
    func testOrdinaryGymBuilderPlansWithEnoughTimeCoverWhatTheGoalRequires() {
        var violations: [String] = []
        var checked = 0
        var strictChecked = 0
        var fullSingleDay = 0
        for goal in TrainingGoal.allCases {
            for level in ExperienceLevel.allCases {
                for days in 1...6 {
                    for minutes in [45, 60, 90] {
                        let s = Self.scenario(goal, level, days: days, shape: Self.gymAssumption, minutes: minutes)
                        let outcome = Self.builderOutcome(s)
                        checked += 1
                        let label = "\(goal.rawValue)/\(level.rawValue)/\(days)T/\(minutes)Min."
                        if !outcome.allIssues.isEmpty {
                            violations.append("FAIL \(label): " + outcome.allIssues.map { "\($0.code): \($0.detail)" }.joined(separator: "; "))
                            continue
                        }
                        // Verteilungskonflikt (mehr Pflicht-Disziplinen als Tage) und leere Pools sind eigene, sichtbare Faelle.
                        if outcome.limitations.contains(where: { $0.code == "distributionConflict" || $0.code == "emptyPool" }) { continue }
                        for dayMinutes in outcome.sessionMinutes where dayMinutes > minutes || dayMinutes < 15 {
                            violations.append("Zeit \(label): Krafttag ~\(dayMinutes) Min. (Vorgabe \(minutes) Min.)")
                        }
                        let coverageNotices = outcome.limitations.filter { $0.subject != nil }
                        // Acht Arbeitsuebungen pro Woche sind das Minimum, um sieben Hauptgruppen UND zwei Zugmuster
                        // (horizontal, vertikal) abzudecken - ab dort ist jede Luecke vermeidbar. Ausnahme: ein EINZIGER
                        // Krafttag, der das Zeitbudget schon fuellt - die Reparaturschritte des Generators tauschen nur
                        // innerhalb eines Muskels, eine andere Auswahl der acht Uebungen ist dort Sache der Zeit.
                        if Self.strengthExercises(outcome.days).count >= 8, Self.isFullSingleStrengthDay(outcome, minutes: minutes) {
                            fullSingleDay += 1
                        } else if Self.strengthExercises(outcome.days).count >= 8 {
                            strictChecked += 1
                            let missingDirect = goal.directlyRequiredMuscles.subtracting(outcome.directMuscles).map(\.rawValue).sorted()
                            let missingPatterns = goal.requiredPatterns.filter { !outcome.patterns.contains($0) }.map(\.rawValue)
                            if !missingDirect.isEmpty || !missingPatterns.isEmpty || !coverageNotices.isEmpty {
                                violations.append("Luecke \(label): nicht direkt \(missingDirect), Muster fehlen \(missingPatterns), Hinweise "
                                    + coverageNotices.map { "\($0.code)[\($0.subject?.key ?? "-")]" }.joined(separator: ",")
                                    + "\n" + Self.describe(outcome.days))
                            }
                        } else if let unexpected = coverageNotices.first(where: { !$0.code.hasPrefix("timeTooShort") }) {
                            violations.append("Hinweis \(label): \(unexpected.code)[\(unexpected.subject?.key ?? "-")] bei weniger als 8 Arbeitsuebungen")
                        }
                    }
                }
            }
        }
        print("=== Gym-Builder mit ausreichend Zeit: \(checked) Plaene geprueft, \(strictChecked) mit >= 8 Arbeitsuebungen streng bewertet, "
              + "\(fullSingleDay) einzelne volle Krafttage ausgenommen, \(violations.count) Verstoesse")
        XCTAssertGreaterThan(strictChecked, 100, "der Test muss die Mehrzahl der Plaene streng bewerten")
        XCTAssertLessThan(fullSingleDay * 10, checked, "die Ausnahme darf nur ein kleiner Randfall bleiben")
        XCTAssertTrue(violations.isEmpty, "\(violations.count) Verstoesse:\n" + violations.prefix(40).joined(separator: "\n"))
    }

    /// Review PR #317: ein einzelner Krafttag, dem nur ein Grundmuster fehlt, weil sein Muskel nur eine Isolation trug
    /// (Schulter-Shrug, Beinstrecker, Power Clean), gewinnt das Muster durch einen Tausch im selben Muskel - der
    /// Analyzer meldet dann weder "Zeit reicht nicht" noch ein FAIL, und Muskeln, Zeit und Equipment bleiben intakt.
    func testSingleStrengthDayGetsItsMissingPatternBySameMuscleSwap() {
        let cases: [(TrainingGoal, ExperienceLevel, Int, [PlanMovementPattern])] = [
            (.hypertrophy, .beginner, 60, [.verticalPush]),
            (.hypertrophy, .beginner, 90, [.verticalPush]),
            (.strength, .beginner, 90, [.verticalPush]),
            (.strength, .advanced, 90, [.verticalPush, .kneeDominant]),
            (.weightLoss, .beginner, 45, [.verticalPush])
        ]
        for (goal, level, minutes, patterns) in cases {
            let s = Self.scenario(goal, level, days: 1, shape: Self.gymAssumption, minutes: minutes)
            let outcome = Self.builderOutcome(s)
            let label = "\(goal.rawValue)/\(level.rawValue)/1T/\(minutes)Min."
            let described = "\n" + Self.describe(outcome.days)
            XCTAssertTrue(outcome.allIssues.isEmpty, "\(label): \(outcome.reason)" + described)
            for pattern in patterns {
                XCTAssertTrue(outcome.patterns.contains(pattern), "\(label): \(pattern.rawValue) fehlt" + described)
            }
            XCTAssertFalse(outcome.limitations.contains { finding in finding.code == "timeTooShortForPattern" && patterns.contains { finding.subject == .pattern($0) } },
                           "\(label): das Muster ist abgedeckt, \"Zeit reicht nicht\" waere falsch" + described)
            XCTAssertTrue(goal.directlyRequiredMuscles.isSubset(of: outcome.directMuscles), "\(label): ein Tausch darf keinen Muskel kosten" + described)
            XCTAssertTrue(outcome.sessionMinutes.allSatisfy { $0 <= minutes }, "\(label): Zeitbudget \(outcome.sessionMinutes)" + described)
            assertNoStretchOrUnavailableEquipment(outcome, profile: UserEquipmentProfile.gymFull)
        }
    }

    /// Warum eine Luecke bewusst offen bleibt - Pflichtangabe jedes Pins in `knownOpenTemplateGaps`.
    private enum GapReason {
        static let benchmarkWod = "Benchmark-WOD (Cindy, EMOM, Auf Zeit): die Vorlage bleibt ein Metcon in ihrer urspruenglichen Methodik; es werden keine Kraftuebungen allein fuer die Matrix ergaenzt."
        static let kettlebellMethodology = "Kettlebell-Methodik (Snatch-EMOM, Komplexe, Metcon): die Vorlage bleibt bei ihrer Trainingsform; es werden keine Kraftuebungen allein fuer die Matrix ergaenzt."
        static let noPullUpBar = "Die Ausstattung der Vorlage hat keine Klimmzugstange (Kurzhanteln/Bank bzw. Kettlebell). Eine Stange waere ein zusaetzliches Pflichtgeraet und schloesse die Vorlage fuer Nutzer ohne Stange aus (Matchmaker-K.O.); fuer Nutzer mit Stange bleibt der Hinweis sichtbar."
    }

    /// Bekannte, ehrlich offene Luecken kuratierter Vorlagen (Vorlage | Ziel | Befund -> BEGRUENDUNG). Jede ist fuer
    /// den Nutzer sichtbar (Hinweis) und im Bericht gelistet; ein Eintrag, der nicht mehr auftritt, laesst den Test
    /// scheitern - die Liste kann nur kleiner werden. Gepinnt ist nur, was die Vorlage nicht ohne Methodik- oder
    /// Ausstattungsbruch schliessen kann (`GapReason`); alles andere ist im Vorlageninhalt behoben.
    private static let knownOpenTemplateGaps: [String: String] = {
        var gaps: [String: String] = [:]
        func pin(_ reason: String, _ templateID: String, _ goals: [TrainingGoal],
                 indirectOnly muscles: [MuscleGroup] = [], lacking patterns: [PlanMovementPattern]) {
            for goal in goals {
                for muscle in muscles {
                    gaps[OnboardingPlanMatrixTests.gapKey(templateID, goal, code: "templateIndirectOnlyMuscle", subject: .muscle(muscle))] = reason
                }
                for pattern in patterns {
                    gaps[OnboardingPlanMatrixTests.gapKey(templateID, goal, code: "templateLacksPattern", subject: .pattern(pattern))] = reason
                }
            }
        }
        for templateID in ["crossfit_bodyweight_rx", "crossfit_bodyweight_scaled"] {
            pin(GapReason.benchmarkWod, templateID, [.functional], indirectOnly: [.shoulders], lacking: [.hipDominant, .verticalPush])
            pin(GapReason.benchmarkWod, templateID, [.weightLoss], lacking: [.hipDominant, .verticalPush])
        }
        pin(GapReason.benchmarkWod, "crossfit_weighted", [.functional, .weightLoss],
            indirectOnly: [.hamstrings], lacking: [.horizontalPull, .verticalPull])
        pin(GapReason.kettlebellMethodology, "kettlebell_advanced", [.functional, .weightLoss],
            indirectOnly: [.hamstrings], lacking: [.verticalPull, .verticalPush])
        pin(GapReason.kettlebellMethodology, "kettlebell_complexes", [.functional, .weightLoss],
            indirectOnly: [.hamstrings], lacking: [.verticalPull])
        pin(GapReason.noPullUpBar, "kettlebell_beginner", [.functional, .weightLoss], lacking: [.verticalPull])
        pin(GapReason.noPullUpBar, "home_gym_1x", [.functional, .hypertrophy, .weightLoss], lacking: [.verticalPull])
        pin(GapReason.noPullUpBar, "home_gym_2x", [.functional, .hypertrophy, .weightLoss], lacking: [.verticalPull])
        pin(GapReason.noPullUpBar, "home_gym_hero", [.hypertrophy], lacking: [.verticalPull])
        return gaps
    }()

    private static func gapKey(_ templateID: String, _ goal: TrainingGoal, code: String, subject: PlanCoverageNotice.Subject?) -> String {
        "\(templateID)|\(goal.rawValue)|\(code)[\(subject?.key ?? "-")]"
    }

    /// Jede kuratierte Vorlage muss fuer ihre EIGENEN Ziele liefern, was das Ziel verlangt (Baseline "hoch": geprueft
    /// wird der Vorlageninhalt, nicht die Baseline-Einstufung; Ausstattung: die Standard-Ausstattung des Vorlagen-Orts).
    /// Vermeidbare Luecken und Bewertungsfehler sind keine hinnehmbaren CONFLICTs - ausser den begruendet gepinnten
    /// (`knownOpenTemplateGaps`). Objektive Defekte (FAIL) prueft dieses Gate nur fuer die Gym-Vorlagen; fuer ALLE
    /// Vorlagen deckt sie `testEveryProgramTemplateIsFreeOfObjectiveDefects` ab.
    func testEveryCuratedTemplateCoversWhatItsOwnGoalsRequire() {
        let classifier = CauseClassifier()
        var violations = Set<String>()
        var seenKnown = Set<String>()
        var checked = 0
        for template in ProgramTemplates.all {
            for goal in template.targetGoals {
                for level in template.targetExperience {
                    var s = Self.scenario(goal, level, days: template.daysPerWeek, shape: Self.baseShape(for: template.targetEnvironment))
                    s.bands = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high)
                    s.bandName = "high"
                    // P0: ein Anfaenger bekommt bei vier freien Tagen standardmaessig drei harte Tage - eine 4-Tage-Vorlage
                    // wird ihm erst nach der ausdruecklichen Bestaetigung der Hoechstzahl angeboten. Geprueft wird ihr
                    // Inhalt auf genau diesem Weg (statt die Vorlage durch die Standard-Empfehlung zu verfehlen).
                    s.useMaximumTrainingDays = template.daysPerWeek > WeeklyLoadPolicy.recommendedTrainingDays(track: s.track)
                    let outcome = Self.resolvedOutcome(template, s, Self.context(s))
                    checked += 1
                    if template.targetEnvironment == .gym, !outcome.allIssues.isEmpty {
                        violations.insert("FAIL \(template.id)/\(goal.rawValue)/\(level.rawValue): " + outcome.allIssues.map(\.code).joined(separator: ","))
                    }
                    for finding in outcome.limitations {
                        let cause = classifier.cause(of: finding, in: outcome)
                        guard cause == .avoidableTemplateGap || cause == .evaluationError else { continue }
                        let key = Self.gapKey(template.id, goal, code: finding.code, subject: finding.subject)
                        if Self.knownOpenTemplateGaps[key] != nil {
                            seenKnown.insert(key)
                        } else {
                            violations.insert("\(cause.rawValue): \(key)")
                        }
                    }
                }
            }
        }
        print("=== Kuratierte Vorlagen x eigene Ziele x Stufen: \(checked) geprueft, begruendet offene Luecken: \(seenKnown.count)")
        XCTAssertGreaterThan(checked, 100)
        XCTAssertTrue(violations.isEmpty, "Vorlagen mit vermeidbarer Luecke fuer ihre eigenen Ziele:\n" + violations.sorted().joined(separator: "\n"))
        XCTAssertEqual(seenKnown, Set(Self.knownOpenTemplateGaps.keys),
                       "eine als offen gelistete Luecke tritt nicht mehr auf (oder umgekehrt) - Liste anpassen:\n"
                           + Set(Self.knownOpenTemplateGaps.keys).symmetricDifference(seenKnown).sorted().joined(separator: "\n"))
    }

    /// Bericht (kein Gate): die begruendet offenen Luecken der kuratierten Nicht-Gym-Vorlagen samt Ursachen-Verteilung
    /// aller Einschraenkungen - mit der Standard-Ausstattung des Orts und "hoher" Baseline, damit nur der Vorlageninhalt
    /// zaehlt. Die Luecken selbst sind oben gepinnt (`knownOpenTemplateGaps`).
    func testReportOpenGapsOfTheNonGymCuratedTemplates() {
        let classifier = CauseClassifier()
        var gaps = Set<String>()
        var byCause: [Cause: Int] = [:]
        var checked = 0
        for template in ProgramTemplates.all where template.targetEnvironment != .gym {
            for goal in template.targetGoals {
                for level in template.targetExperience {
                    var s = Self.scenario(goal, level, days: template.daysPerWeek, shape: Self.baseShape(for: template.targetEnvironment))
                    s.bands = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high)
                    s.bandName = "high"
                    // P0: ein Anfaenger bekommt bei vier freien Tagen standardmaessig drei harte Tage - eine 4-Tage-Vorlage
                    // wird ihm erst nach der ausdruecklichen Bestaetigung der Hoechstzahl angeboten. Geprueft wird ihr
                    // Inhalt auf genau diesem Weg (statt die Vorlage durch die Standard-Empfehlung zu verfehlen).
                    s.useMaximumTrainingDays = template.daysPerWeek > WeeklyLoadPolicy.recommendedTrainingDays(track: s.track)
                    let outcome = Self.resolvedOutcome(template, s, Self.context(s))
                    checked += 1
                    for finding in outcome.limitations {
                        let cause = classifier.cause(of: finding, in: outcome)
                        byCause[cause, default: 0] += 1
                        if cause == .avoidableTemplateGap || cause == .evaluationError {
                            gaps.insert("\(template.id)|\(goal.rawValue)|\(finding.code)[\(finding.subject?.key ?? "-")] -> \(cause.rawValue)")
                        }
                    }
                }
            }
        }
        print("=== Uebrige kuratierte Vorlagen x eigene Ziele x Stufen: \(checked) geprueft, Ursachen der Einschraenkungen: "
            + byCause.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.key.rawValue)=\($0.value)" }.joined(separator: ", "))
        for gap in gaps.sorted() { print("    VORLAGEN-LUECKE \(gap)") }
        XCTAssertGreaterThan(checked, 20)
    }

    /// Bericht (kein Gate): geschaetzte Dauer je Tag aller kuratierten Vorlagen (Basistage, gemeinsame Schaetzung
    /// `PlanTimeEstimate`). Zeigt vor allem die Zeitformat-Tage, die vorher 0 s ergaben; "nicht schaetzbar" = Einheit ohne
    /// verlaessliche Dauer (gilt bei vorgegebenem Zeitbudget nie automatisch als passend).
    func testReportCuratedTemplateDayDurations() {
        for template in ProgramTemplates.all {
            let parts = template.days.map { day -> String in
                let label = day.timeFormat?.rawValue ?? "Kraft"
                guard let seconds = PlanTimeEstimate.seconds(of: day) else { return "\(day.name) [\(label)]: nicht schaetzbar" }
                return "\(day.name) [\(label)]: \((seconds + 30) / 60) Min."
            }
            print("VORLAGEN-DAUER \(template.id): " + parts.joined(separator: "; "))
        }
        XCTAssertFalse(ProgramTemplates.all.isEmpty)
    }

    /// Die Abdeckung im Bericht entspricht der gemeinsamen Logik (`PlanMuscleCoverage`), neu berechnet aus den
    /// tatsaechlichen Arbeitsuebungen des Plans - Analyzer und Generator zaehlen nicht verschieden.
    func testAnalyzerCoverageMatchesTheSharedCoverageLogicOnGeneratedPlans() {
        var mismatches: [String] = []
        let majors = Set(PlanMuscleCoverage.majorMuscles)
        for goal in TrainingGoal.allCases {
            for level in ExperienceLevel.allCases {
                for days in 1...2 {
                    for minutes in [30, 45, 60] {
                        let s = Self.scenario(goal, level, days: days, shape: Self.gymAssumption, minutes: minutes)
                        let outcome = Self.builderOutcome(s)
                        let working = Self.strengthExercises(outcome.days).compactMap { ExerciseLibraryData.byName[$0.name] }
                        let coverage = PlanMuscleCoverage(templates: working)
                        let label = "\(goal.rawValue)/\(level.rawValue)/\(days)T/\(minutes)Min."
                        if outcome.directMuscles != coverage.direct.intersection(majors) {
                            mismatches.append("direkt \(label): Bericht \(Self.names(outcome.directMuscles)) vs. \(Self.names(coverage.direct.intersection(majors)))")
                        }
                        if outcome.indirectMuscles != coverage.indirect.intersection(majors) {
                            mismatches.append("indirekt \(label): Bericht \(Self.names(outcome.indirectMuscles)) vs. \(Self.names(coverage.indirect.intersection(majors)))")
                        }
                    }
                }
            }
        }
        XCTAssertTrue(mismatches.isEmpty, mismatches.prefix(20).joined(separator: "\n"))
    }

    /// Review PR #317 (P1): wer Kniebeugen, Rumaenisches Kreuzheben oder Beinpresse trainiert, belastet das
    /// Gesaess - die App darf es dann nie als "gar nicht trainiert" melden (hoechstens als "nur indirekt").
    private func assertGlutesNeverReportedUntrainedWhenLoaded(
        _ outcome: Outcome, file: StaticString = #filePath, line: UInt = #line
    ) {
        let coverage = PlanMuscleCoverage(templates: Self.strengthExercises(outcome.days).compactMap { ExerciseLibraryData.byName[$0.name] })
        guard coverage.load(of: .glutes) != .missing else { return }
        let untrained = outcome.limitations.filter {
            $0.subject == .muscle(.glutes) && ["templateLacksMuscle", "poolLacksMuscle", "timeTooShortForMuscle"].contains($0.code)
        }
        XCTAssertTrue(untrained.isEmpty, "\(outcome.scenario.label) [\(outcome.path)]: Gesaess belastet, aber als nicht trainiert gemeldet: \(untrained.map(\.code))\n\(Self.describe(outcome.days))", file: file, line: line)
        XCTAssertEqual(outcome.directMuscles.contains(.glutes), coverage.direct.contains(.glutes), "\(outcome.path): Bericht und gemeinsame Logik weichen ab", file: file, line: line)
    }

    /// Jede als "GIF ausstehend" gelistete Luecke besteht tatsaechlich noch: kein Katalog-Eintrag deckt den
    /// Gegenstand fuer dieses Equipment ab (auch nicht ueber die Erfahrungsstufe) - sonst waere die Liste veraltet.
    func testPendingCatalogGapsAreStillGaps() {
        let shapes = Dictionary(uniqueKeysWithValues: Self.extendedShapes.map { ($0.name, $0) })
        for key in Self.pendingCatalogGaps.keys.sorted() {
            let parts = key.split(separator: "|").map(String.init)
            guard parts.count == 2, let shape = shapes[parts[0]] else { XCTFail("unbekanntes Profil in \(key)"); continue }
            let s = Self.scenario(.hypertrophy, .advanced, days: 3, shape: shape)
            let context = Self.context(s)
            let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
                goal: s.goal, enduranceModality: s.modality, totalDaysPerWeek: s.days,
                sessionDurationMinutes: s.minutes, experience: .advanced,
                equipmentPreferences: context.builderEquipmentPreferences
            ).filter { !$0.kind.isCardio }
            let pool = selections.flatMap {
                PlanGenerator.strengthPool(
                    for: $0, baselineBands: BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high),
                    equipmentProfile: context.effectiveProfile
                )
            }.filter(PlanMuscleCoverage.isStrengthStimulus)
            let covered = Set(pool.map { "pattern." + $0.planPattern.rawValue }).union(pool.map { "muscle." + $0.primaryMuscle.rawValue })
            XCTAssertFalse(covered.contains(parts[1]), "\(key) ist keine Luecke mehr - Eintrag aus pendingCatalogGaps (und aus exercise_remediation_decisions.json) entfernen")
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
        assertGlutesNeverReportedUntrainedWhenLoaded(recommended)
        assertGlutesNeverReportedUntrainedWhenLoaded(builder)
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
        assertGlutesNeverReportedUntrainedWhenLoaded(recommended)
        assertGlutesNeverReportedUntrainedWhenLoaded(builder)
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
        // Der Builder fuellt alle sieben Tage (harte Tage + "Aktive Erholung"); die Empfehlung kann eine Vorlage nur fuer die
        // harten Tage sein - die freien Tage sind dann keine Plantage.
        assertSound(builder, days: 7)
        assertSound(recommended, days: recommended.kind == .template ? WeeklyLoadPolicy.recommendedTrainingDays(track: .starter) : 7)
        // Kein Expertenplan fuer einen Starter: Templates ohne "beginner"-Tag sind ausgeschlossen.
        if recommended.kind == .template {
            let id = String(recommended.path.dropFirst("template:".count))
            XCTAssertTrue(ProgramTemplates.all.first { $0.id == id }?.targetExperience.contains(.beginner) ?? false)
        }
        // P0: sieben freie Tage sind keine sieben harten Einheiten - ein Anfaenger bekommt standardmaessig DREI harte Tage
        // (Empfehlung UND Builder, dieselbe Regel); vier erst nach ausdruecklicher Bestaetigung.
        for outcome in [recommended, builder] {
            XCTAssertEqual(outcome.trainingDayCount, WeeklyLoadPolicy.recommendedTrainingDays(track: .starter),
                           "\(outcome.path): harte Tage\n\(Self.describe(outcome.days))")
        }
        XCTAssertEqual(builder.recoveryDayCount, 4, "die uebrigen vier Tage sind Aktive Erholung")
        var confirmed = s
        confirmed.useMaximumTrainingDays = true
        for outcome in [Self.recommended(confirmed), Self.builderOutcome(confirmed)] {
            XCTAssertEqual(outcome.trainingDayCount, WeeklyLoadPolicy.maxTrainingDays(track: .starter),
                           "\(outcome.path) mit bestaetigter Hoechstzahl: harte Tage\n\(Self.describe(outcome.days))")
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

        // #318 Punkt 4: auch die empfohlene VORLAGE ist fuer Wiedereinsteiger dosiert (vorher nur der Builder) -
        // ein Satz weniger und mehr RIR-Puffer als dieselbe Vorlage ohne Dosierung, Uebung fuer Uebung.
        guard !recommended.isBuilder,
              let template = ProgramTemplates.all.first(where: { "template:" + $0.id == recommended.path }) else {
            return XCTFail("Persona 14 erwartet eine empfohlene Vorlage, ist: \(recommended.path)")
        }
        let undosed = PlanSelectionResolver.resolve(
            template: template, profile: Self.context(returner).effectiveProfile,
            context: SubstitutionContext(goal: returner.goal, experienceTrack: returner.track)
        ).withBaselineSubstitution(bands: returner.bands)
        let before = Self.strengthExercises(undosed.days), after = Self.strengthExercises(recommended.days)
        XCTAssertEqual(after.map(\.name), before.map(\.name), "die Dosierung aendert keine Uebung")
        XCTAssertLessThan(after.map(\.sets).reduce(0, +), before.map(\.sets).reduce(0, +), "Vorlage fuer Wiedereinsteiger = weniger Saetze")
        XCTAssertTrue(zip(before, after).allSatisfy { $0.sets >= $1.sets && $1.targetRir >= $0.targetRir }, "nie mehr Saetze, nie weniger RIR")
        func meanRir(_ exercises: [ExerciseSpec]) -> Float { exercises.map(\.targetRir).reduce(0, +) / Float(max(1, exercises.count)) }
        XCTAssertGreaterThan(meanRir(after), meanRir(before), "Vorlage fuer Wiedereinsteiger = mehr RIR-Puffer")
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
                ExerciseSpec(name: "Bench Press", sets: 3, repsMin: 5, repsMax: 5, restSeconds: 90),              // Langhantel: Equipment verletzt
                ExerciseSpec(name: "Bench Press", sets: 3, repsMin: 5, repsMax: 5, restSeconds: 90),              // doppelt
                ExerciseSpec(name: "Gibt es nicht", sets: 3, repsMin: 8, repsMax: 12),                            // unbekannt
                ExerciseSpec(name: "Dumbbell Bench Press", sets: 9, repsMin: 8, repsMax: 40, restSeconds: 5, targetRir: 7), // Saetze/Wdh./Pause/RIR
                ExerciseSpec(name: "Plank", sets: 3, repsMin: 5, repsMax: 8),                                     // Haltezeit
                ExerciseSpec(name: "Hamstring Stretch", sets: 3, repsMin: 8, repsMax: 12),                     // Dehnung als Arbeitssatz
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

    func testGymAssumptionSeedsTheBuilderWithEveryEquipmentCategoryExceptKettlebellAndBand() {
        let context = EquipmentPlanningResolver.resolve(environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false)
        // P1 Planwahl: Kettlebell und Widerstandsband gehoeren nicht zur unbelegten Gym-Annahme; der Katalog behaelt
        // sie, und die ausdrueckliche Wahl im Plan-Assistenten nimmt sie auf (`UserEquipmentProfile.admitting`).
        XCTAssertEqual(context.builderEquipmentPreferences, Set(Equipment.allCases).subtracting([.kettlebell, .band]))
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
