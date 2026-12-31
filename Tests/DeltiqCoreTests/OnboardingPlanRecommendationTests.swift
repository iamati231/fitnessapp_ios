import XCTest
@testable import DeltiqCore

/// P0 Onboarding-Planempfehlung (Geraete-Abnahme): Ziel x Tage x Anfaenger/Wiedereinsteiger lieferte in 38 von 70
/// Kombinationen keine Empfehlung (Katalog ohne passende Vorlage -> leeres Ergebnis -> nur ein Plan-Builder-Knopf),
/// und die uebrigen waren teils nicht zielgerecht (Muskelaufbau mit zwei Lauftagen, weil `hybrid_beginner` wegen seines
/// `.hybrid`-Tags jedem Ziel angeboten wurde). Diese Tests laufen ueber EXAKT den Weg der App
/// (`OnboardingPlanMatrixTests.recommended` -> `OnboardingPlanRecommender.recommend`, derselbe Aufruf wie
/// `OnboardingView.planRecommendation`) und bewerten den INHALT der Plaene, nicht nur ihre Anzahl.
///
/// Wie `OnboardingPlanMatrixTests` sammeln alle Tests ihre Verstoesse in EINER Meldung (ein roter CI-Lauf liefert die
/// vollstaendige Liste) und drucken die Ergebnisse (Zeilen `P0ROW|...` und `P0PLAN`) fuer den Vorher/Nachher-Bericht.
final class OnboardingPlanRecommendationTests: XCTestCase {

    private typealias Matrix = OnboardingPlanMatrixTests
    private typealias Outcome = OnboardingPlanMatrixTests.Outcome
    private typealias Scenario = OnboardingPlanMatrixTests.Scenario

    // MARK: - Inhaltliche Hilfen

    /// Ein Ausdauertag (Laufen/Radfahren) - ob die Vorlage ihn auf Tages- oder Uebungsebene kennzeichnet.
    private static func isSportDay(_ day: DaySpec) -> Bool {
        day.enduranceSportKind != nil || day.exercises.contains { $0.enduranceSportKind != nil }
    }

    private static func sportKinds(_ days: [DaySpec]) -> Set<TrainingTypeKind> {
        var kinds = Set<TrainingTypeKind>()
        for day in days {
            if let kind = day.enduranceSportKind { kinds.insert(kind) }
            for exercise in day.exercises {
                if let kind = exercise.enduranceSportKind { kinds.insert(kind) }
            }
        }
        return kinds
    }

    private static func workingSets(_ days: [DaySpec]) -> Int {
        Matrix.strengthExercises(days).reduce(0) { $0 + $1.sets }
    }

    private static func maxSets(_ days: [DaySpec]) -> Int {
        Matrix.strengthExercises(days).map(\.sets).max() ?? 0
    }

    private static func maxRir(_ days: [DaySpec]) -> Float {
        Matrix.strengthExercises(days).map(\.targetRir).max() ?? 0
    }

    private static func rirText(_ value: Float) -> String { String(format: "%.1f", Double(value)) }

    /// Laengste Folge harter Tage hintereinander (Erholungstage unterbrechen sie).
    private static func longestHardRun(_ days: [DaySpec]) -> Int {
        var longest = 0
        var current = 0
        for day in days {
            if ActiveRecoveryDay.isRecoveryDay(day) { current = 0 } else { current += 1; longest = max(longest, current) }
        }
        return longest
    }

    private static func dayLabel(_ day: DaySpec) -> String {
        if ActiveRecoveryDay.isRecoveryDay(day) { return "\(day.sequenceIndex) Aktive Erholung" }
        if isSportDay(day) { return "\(day.sequenceIndex) \(day.name) [Ausdauer]" }
        let sets = day.exercises.filter { !$0.isCardio && $0.role == .workingSet }.reduce(0) { $0 + $1.sets }
        return "\(day.sequenceIndex) \(day.name) [\(day.exercises.count) Ueb., \(sets) Saetze]"
    }

    /// Eine parsebare Ergebniszeile je Kombination (Grundlage der Vorher/Nachher-Tabelle).
    private static func row(_ outcome: Outcome) -> String {
        let s = outcome.scenario
        let strength = Matrix.strengthExercises(outcome.days)
        let rirs = Set(strength.map(\.targetRir)).sorted().map { rirText($0) }.joined(separator: "/")
        return "P0ROW|\(s.goal.rawValue)|\(s.track.rawValue)|\(s.days)|\(outcome.kind.rawValue)|\(outcome.path)|"
            + "hart \(outcome.trainingDayCount)|erholung \(outcome.recoveryDayCount)|"
            + "Saetze \(strength.reduce(0) { $0 + $1.sets })|RIR \(rirs.isEmpty ? "-" : rirs)|"
            + outcome.days.map { dayLabel($0) }.joined(separator: " ; ")
    }

    // MARK: - Verstoss-Pruefungen (je Plan; leere Liste = in Ordnung)

    /// Tagesanzahl, Tagesart und Wochenlast: harte Tage nach der Empfehlung (`WeeklyLoadPolicy`); eine erzeugte Woche fuellt
    /// alle freien Tage, der Rest ist "Aktive Erholung" gleichmaessig zwischen den harten Tagen. Eine Vorlage belegt nur
    /// ihre eigenen Tage (die freien Tage dazwischen sind frei).
    private static func structureViolations(_ outcome: Outcome) -> [String] {
        let s = outcome.scenario
        let request = Matrix.request(s, Matrix.context(s))
        var found: [String] = []
        let expectedDays = outcome.kind == .template ? request.matchingDays : s.days
        if outcome.days.count != expectedDays { found.append("\(outcome.days.count) Tage statt \(expectedDays)") }
        if outcome.days.contains(where: { $0.exercises.isEmpty }) { found.append("leerer Tag") }
        let training = request.trainingDays
        if outcome.trainingDayCount > training { found.append("\(outcome.trainingDayCount) harte Tage > \(training) erlaubt") }
        guard outcome.kind == .generated else { return found }
        if outcome.trainingDayCount != training {
            found.append("\(outcome.trainingDayCount) harte Tage statt \(training)")
        }
        if outcome.recoveryDayCount != s.days - training {
            found.append("\(outcome.recoveryDayCount) Erholungstage statt \(s.days - training)")
        }
        let separators = min(outcome.recoveryDayCount, max(outcome.trainingDayCount - 1, 0))
        let allowedRun = (outcome.trainingDayCount + separators) / (separators + 1)
        if Self.longestHardRun(outcome.days) > allowedRun {
            found.append("\(Self.longestHardRun(outcome.days)) harte Tage hintereinander (hoechstens \(allowedRun) bei gleichmaessiger Verteilung)")
        }
        if outcome.days.first.map(ActiveRecoveryDay.isRecoveryDay) == true { found.append("Woche beginnt mit einem Erholungstag") }
        return found
    }

    /// Zielgerechter Inhalt: Kraftziele ohne Lauftage, Abnehmen/Funktionell mit Krafttraining, Hybrid = Kraft + gewaehlte
    /// Ausdauer, Ausdauer mit den gewaehlten Disziplinen.
    private static func goalFitViolations(_ outcome: Outcome) -> [String] {
        let s = outcome.scenario
        let training = outcome.days.filter { !ActiveRecoveryDay.isRecoveryDay($0) }
        let sportDays = training.filter { isSportDay($0) }
        let otherDays = training.filter { !isSportDay($0) }
        var found: [String] = []
        if training.isEmpty { found.append("kein Trainingstag") }
        switch s.goal {
        case .hypertrophy, .strength:
            if !sportDays.isEmpty {
                found.append("Kraftziel mit Ausdauertag(en): " + sportDays.map(\.name).joined(separator: ", "))
            }
        case .weightLoss, .functional:
            if otherDays.isEmpty { found.append("kein Krafttag (Muskelerhalt)") }
        case .endurance:
            if sportDays.isEmpty { found.append("kein Ausdauertag") }
        case .hybrid:
            if sportDays.isEmpty { found.append("kein Ausdauertag") }
            if otherDays.isEmpty { found.append("kein Krafttag") }
        }
        if s.goal == .endurance || s.goal == .hybrid, let modality = s.modality {
            let missing = Set(modality.trainingTypeKinds).subtracting(sportKinds(training))
            if !missing.isEmpty { found.append("gewaehlte Disziplin fehlt: " + missing.map(\.rawValue).sorted().joined(separator: ", ")) }
        }
        return found
    }

    private static func equipmentViolations(_ outcome: Outcome) -> [String] {
        let profile = Matrix.context(outcome.scenario).effectiveProfile
        guard PlanEquipmentChecker.check(days: outcome.days, against: profile).isUnavailable else { return [] }
        return ["Ausstattung verletzt"]
    }

    /// Dosierung der erzeugten Plaene: Anfaenger/Erfahrene 3 Saetze, Wiedereinsteiger hoechstens 2 (`ReturnerDosing`).
    private static func dosingViolations(_ outcome: Outcome) -> [String] {
        guard outcome.kind == .generated else { return [] }
        let limit = outcome.scenario.track == .returner ? 2 : 3
        let tooMany = Matrix.strengthExercises(outcome.days).filter { $0.sets > limit }
        return tooMany.isEmpty ? [] : ["mehr als \(limit) Saetze: " + tooMany.prefix(3).map { "\($0.name) \($0.sets)" }.joined(separator: ", ")]
    }

    /// Alle Pruefungen eines Plans, jede mit Kombination und Pfad beschriftet.
    private static func violations(of outcome: Outcome) -> [String] {
        let s = outcome.scenario
        var found = structureViolations(outcome) + goalFitViolations(outcome)
            + equipmentViolations(outcome) + dosingViolations(outcome)
        if !outcome.allIssues.isEmpty {
            found.append("Qualitaetsbefund: " + outcome.allIssues.map { "\($0.code) \($0.detail)" }.joined(separator: "; "))
        }
        return found.map { "\(s.label) [\(outcome.path)]: \($0)" }
    }

    private func assertNoViolations(
        _ title: String, _ violations: [String], checked: Int, file: StaticString = #filePath, line: UInt = #line
    ) {
        print("=== \(title): \(checked) Kombinationen geprueft, \(violations.count) Verstoesse")
        XCTAssertTrue(
            violations.isEmpty, "\(title): \(violations.count) Verstoesse:\n" + violations.prefix(60).joined(separator: "\n"),
            file: file, line: line
        )
    }

    // MARK: - Die 70 gemeldeten Kombinationen

    private static let reportedGoals: [TrainingGoal] = [.hypertrophy, .strength, .hybrid, .weightLoss, .functional]
    private static let reportedTracks: [ExperienceTrack] = [.starter, .returner]

    /// 5 Ziele x 7 Tage x Starter/Wiedereinsteiger, Gym - die Tabelle aus der Geraete-Abnahme.
    private static func reportedScenarios() -> [Scenario] {
        var scenarios: [Scenario] = []
        for goal in reportedGoals {
            for track in reportedTracks {
                for days in 1...7 {
                    scenarios.append(Matrix.scenario(
                        goal, track.asExperienceLevel, days: days, shape: Matrix.gymAssumption, track: track
                    ))
                }
            }
        }
        return scenarios
    }

    func testTheSeventyReportedCombinationsAllGetAGoalFittingRecommendation() {
        let scenarios = Self.reportedScenarios()
        XCTAssertEqual(scenarios.count, 70, "5 Ziele x 7 Tage x 2 Tracks (Starter, Wiedereinsteiger)")
        var violations: [String] = []
        var outcomes: [Outcome] = []
        var conflicts: [String] = []
        for s in scenarios {
            let outcome = Matrix.recommended(s)
            outcomes.append(outcome)
            let unavoidable = GoalDrivenPlanSelectionBuilder.distributionConflict(
                goal: s.goal, enduranceModality: s.modality, totalDaysPerWeek: s.days
            ) != nil
            if outcome.kind == .conflict {
                if unavoidable {
                    conflicts.append("\(s.goal.rawValue)/\(s.days)d/\(s.track.rawValue)")
                } else {
                    violations.append("\(s.label): keine Empfehlung, obwohl der Generator einen Plan erzeugen kann [\(outcome.path)]")
                }
                continue
            }
            violations += Self.violations(of: outcome)
        }

        let kinds = Dictionary(grouping: outcomes, by: { $0.kind.rawValue }).mapValues(\.count)
            .sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
        print("=== P0 Onboarding-Empfehlung, 70 gemeldete Kombinationen (Gym-Annahme): \(kinds)")
        for outcome in outcomes { print(Self.row(outcome)) }
        for outcome in outcomes where outcome.kind != .conflict {
            print("=== P0PLAN \(outcome.scenario.label) -> \(outcome.path)")
            print(Matrix.describe(outcome.days))
        }

        // Die EINZIGEN echten Konflikte: Hybrid mit Laufen braucht mindestens 2 Tage (ein Kraft- und ein Lauftag) - an
        // einem einzigen Tag gibt es keinen Plan, die Karte nennt den Grund und bietet "auf 2 Tage erhoehen" an.
        XCTAssertEqual(conflicts.sorted(), ["hybrid/1d/returner", "hybrid/1d/starter"], "nur Hybrid an einem Tag ist unloesbar")
        assertNoViolations("P0 70 Kombinationen", violations, checked: scenarios.count)
    }

    /// Mehr freie Tage duerfen nicht automatisch mehr Wochenvolumen heissen: ab der empfohlenen Zahl harter Tage
    /// (`WeeklyLoadPolicy`) bleibt der Wochenumfang je Planart gleich - dieselbe Vorlage bzw. dieselben Arbeitssaetze eines
    /// erzeugten Plans; die uebrigen Tage sind frei oder Aktive Erholung.
    func testWeeklyVolumeStopsGrowingOnceTheHardDayCapIsReached() {
        var violations: [String] = []
        var compared = 0
        for goal in Self.reportedGoals {
            for track in Self.reportedTracks {
                let cap = WeeklyLoadPolicy.recommendedTrainingDays(track: track)
                var setsByPath: [String: [Int: Int]] = [:]
                for days in cap...7 {
                    let outcome = Matrix.recommended(Matrix.scenario(
                        goal, track.asExperienceLevel, days: days, shape: Matrix.gymAssumption, track: track
                    ))
                    guard outcome.kind != .conflict else { continue }
                    setsByPath[outcome.path, default: [:]][days] = Self.workingSets(outcome.days)
                    compared += 1
                }
                for (path, byDays) in setsByPath where Set(byDays.values).count > 1 {
                    violations.append("\(goal.rawValue)/\(track.rawValue) [\(path)]: Wochensaetze je Tagesanzahl \(byDays.sorted { $0.key < $1.key })")
                }
            }
        }
        XCTAssertGreaterThan(compared, 20, "der Vergleich muss tatsaechlich Plaene sehen")
        assertNoViolations("Wochenvolumen ab Obergrenze", violations, checked: compared)
    }

    /// Vereinfachtes Gym-Onboarding: ohne Erfassung gilt die Standardannahme, aber "individuell ausgeschlossene Geraete
    /// haben immer Vorrang" - kein empfohlener Plan (Vorlage oder erzeugt) enthaelt eine Uebung, die ein ausgeschlossenes
    /// Geraet braucht.
    func testGymAssumptionNeverPlansAnExerciseOfAnExcludedDevice() {
        var violations: [String] = []
        var checked = 0
        for goal in Self.reportedGoals {
            for track in [ExperienceTrack.starter, .returner, .experienced] {
                for days in 1...7 {
                    let s = Matrix.scenario(goal, track.asExperienceLevel, days: days, shape: Matrix.gymWithExclusions, track: track)
                    let profile = Matrix.context(s).effectiveProfile
                    XCTAssertEqual(profile.availability(for: .cableStation), .unavailable, "der Ausschluss muss im Planungsprofil ankommen")
                    let outcome = Matrix.recommended(s)
                    guard outcome.kind != .conflict else { continue }
                    checked += 1
                    for exercise in outcome.days.flatMap(\.exercises) where exercise.role == .workingSet && !exercise.isCardio {
                        guard let requirement = ExerciseLibraryData.byName[exercise.name]?.equipmentRequirement else { continue }
                        if case .unmet = requirement.evaluate(against: profile) {
                            violations.append("\(s.label): \(exercise.name) braucht ein ausgeschlossenes Geraet")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 40, "der Vergleich muss tatsaechlich Plaene sehen")
        assertNoViolations("Gym-Ausschluesse im empfohlenen Plan", violations, checked: checked)
    }

    /// Mehr freie Tage duerfen nicht automatisch mehr Saetze je Muskel heissen: bei ERZEUGTEN Plaenen liegt kein Muskel
    /// ueber der Obergrenze (`WeeklyLoadPolicy.weeklyEffectiveSetCeiling`), solange sich noch ein Satz wegnehmen laesst
    /// (nie unter zwei Saetze je Uebung, nie eine Uebung entfernen). Gemessen vorher: bis zu 28,5 effektive Saetze bei
    /// sechs Tagen (Erfahrene, Funktional, Schultern). Kuratierte Vorlagen sind davon ausgenommen - sie werden nur gemessen
    /// (P0VOL-Zeilen; Erfahrene mit 5-6 Tagen liegen dort bei bis zu 34, siehe docs/TRAININGSPLANUNG_EVIDENZ.md, Entscheidung d).
    func testGeneratedWeeklyVolumeStaysUnderTheCeilingWhereItCanBeReduced() {
        var violations: [String] = []
        var checked = 0
        var trimmedPlans = 0
        for goal in TrainingGoal.allCases {
            for track in [ExperienceTrack.starter, .returner, .experienced] {
                let ceiling = WeeklyLoadPolicy.weeklyEffectiveSetCeiling(track: track)
                for days in 1...7 {
                    // Der Generator selbst, ueber das ganze Raster - die Empfehlung waehlt bei passender Tageszahl zuerst
                    // eine kuratierte Vorlage (die nicht gedeckelt wird) und erzeugt deshalb nur wenige Plaene.
                    let scenario = Matrix.scenario(goal, track.asExperienceLevel, days: days, shape: Matrix.gymAssumption, track: track)
                    guard let generated = Self.generatedPlan(scenario) else { continue }
                    let planDays = generated.result.days.map(\.spec)
                    checked += 1
                    let volume = PlanMuscleVolume(days: planDays)
                    for muscle in MuscleGroup.allCases where volume.effectiveSets(of: muscle) > ceiling {
                        let stillReducible = planDays.flatMap(\.exercises).contains { exercise in
                            guard exercise.sets > 2, let stimulus = PlanMuscleVolume.stimulus(of: exercise) else { return false }
                            return stimulus.primary == muscle || stimulus.secondary.contains(muscle)
                        }
                        if stillReducible {
                            violations.append("\(goal.rawValue)/\(track.rawValue)/\(days)d: \(muscle.rawValue) \(volume.effectiveSets(of: muscle)) > \(ceiling)")
                        }
                    }
                    if track == .experienced, days >= 5 { trimmedPlans += 1 }
                }
            }
        }
        XCTAssertGreaterThan(checked, 80, "der Vergleich muss tatsaechlich erzeugte Plaene sehen")
        XCTAssertGreaterThan(trimmedPlans, 0, "Erfahrene mit fuenf bis sieben Tagen muessen im Vergleich vorkommen")
        assertNoViolations("Wochenvolumen je Muskel unter der Obergrenze", violations, checked: checked)
    }

    /// "Identische Vorlage" fuer Starter und Wiedereinsteiger ist nur dann in Ordnung, wenn die Dosierung wirklich
    /// angepasst ist: weniger Saetze, mehr Reserve - bei erzeugten Plaenen immer, bei Vorlagen nie das Gegenteil.
    func testReturnerRecommendationIsDosedLowerThanStarterOnTheSamePlan() {
        var violations: [String] = []
        var compared = 0
        var generatedPairs = 0
        var generatedStrictlyLower = 0
        var differentPaths = 0
        for goal in Self.reportedGoals {
            for days in 1...7 {
                let starter = Matrix.recommended(Matrix.scenario(goal, .beginner, days: days, shape: Matrix.gymAssumption, track: .starter))
                let returner = Matrix.recommended(Matrix.scenario(goal, .beginner, days: days, shape: Matrix.gymAssumption, track: .returner))
                guard starter.kind != .conflict, returner.kind != .conflict else { continue }
                guard starter.path == returner.path else { differentPaths += 1; continue }
                let label = "\(goal.rawValue)/\(days)d [\(starter.path)]"
                let starterSets = Self.workingSets(starter.days), returnerSets = Self.workingSets(returner.days)
                compared += 1
                if returnerSets > starterSets { violations.append("\(label): Wiedereinsteiger \(returnerSets) Saetze > Starter \(starterSets)") }
                if Self.maxRir(returner.days) < Self.maxRir(starter.days) {
                    violations.append("\(label): Wiedereinsteiger weniger Reserve (RIR \(Self.rirText(Self.maxRir(returner.days))) < \(Self.rirText(Self.maxRir(starter.days))))")
                }
                if starter.kind == .generated {
                    generatedPairs += 1
                    if returnerSets < starterSets { generatedStrictlyLower += 1 } else { violations.append("\(label): erzeugter Plan ohne geringere Dosierung fuer Wiedereinsteiger") }
                }
            }
        }
        print("=== Dosierung Starter vs. Wiedereinsteiger: \(compared) gleiche Plaene verglichen, davon \(generatedPairs) erzeugt "
              + "(\(generatedStrictlyLower) mit weniger Saetzen), \(differentPaths) mit unterschiedlichem Plan")
        XCTAssertGreaterThan(compared, 20)
        assertNoViolations("Dosierung Wiedereinsteiger", violations, checked: compared)
    }

    // MARK: - Dosierungsregeln des erzeugten Plans (keine Mehrfachreduktion)

    private static let veryLowBands = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)

    /// Die Antworten des Szenarios samt optionalem Start-Check/Wunsch fuer die erste Woche - derselbe Aufruf wie
    /// `OnboardingPlanRecommender.recommend`, nur ohne den Katalog zu fragen (`generate`).
    private static func generatedPlan(
        _ s: Scenario, bands: BaselineBands? = nil, firstWeek: FirstWeekIntensity? = nil
    ) -> GeneratedPlanRecommendation? {
        let base = Matrix.request(s, Matrix.context(s))
        let request = OnboardingPlanRequest(
            goal: base.goal, track: base.track, days: base.days, environment: base.environment,
            equipmentContext: base.equipmentContext, confirmedLegacyEquipment: base.confirmedLegacyEquipment,
            enduranceModality: base.enduranceModality, sessionMinutes: base.sessionMinutes,
            baselineBands: bands ?? base.baselineBands, firstWeekIntensity: firstWeek
        )
        if case let .generated(generated) = OnboardingPlanRecommender.generate(request) { return generated }
        return nil
    }

    func testGeneratedPlanKeepsTheDosingRulesWithoutStackingReductions() {
        var violations: [String] = []
        var checked = 0
        for goal in [TrainingGoal.hypertrophy, .strength, .weightLoss, .functional] {
            let starter = Matrix.scenario(goal, .beginner, days: 4, shape: Matrix.gymAssumption, track: .starter)
            let returner = Matrix.scenario(goal, .beginner, days: 4, shape: Matrix.gymAssumption, track: .returner)
            guard let plain = Self.generatedPlan(starter),
                  let gentle = Self.generatedPlan(starter, firstWeek: .veryEasy),
                  let returnerPlain = Self.generatedPlan(returner),
                  let returnerGentle = Self.generatedPlan(returner, firstWeek: .veryEasy),
                  let returnerVeryLow = Self.generatedPlan(returner, bands: Self.veryLowBands)
            else { violations.append("\(goal.rawValue): kein erzeugter Plan"); continue }
            checked += 1
            func days(_ plan: GeneratedPlanRecommendation) -> [DaySpec] { plan.result.days.map(\.spec) }
            let label = goal.rawValue
            // Sanfte erste Woche = dieselbe Dosis wie der Wiedereinsteiger-Track (ein Satz weniger, mehr Reserve) ...
            if Self.workingSets(days(gentle)) != Self.workingSets(days(returnerPlain)) || Self.maxRir(days(gentle)) != Self.maxRir(days(returnerPlain)) {
                violations.append("\(label): sanfte erste Woche dosiert anders als Wiedereinsteiger")
            }
            if Self.workingSets(days(gentle)) >= Self.workingSets(days(plain)) {
                violations.append("\(label): sanfte erste Woche reduziert die Saetze nicht")
            }
            // ... und wer beides ist, bekommt die Regel genau einmal.
            if Self.workingSets(days(returnerGentle)) != Self.workingSets(days(returnerPlain)) || Self.maxRir(days(returnerGentle)) != Self.maxRir(days(returnerPlain)) {
                violations.append("\(label): Wiedereinsteiger + sanfte Woche doppelt reduziert")
            }
            // "sehr niedrig" im Start-Check kommt nie zusaetzlich zur Plan-Dosierung des Wiedereinsteigers dazu.
            if Self.maxRir(days(returnerVeryLow)) != Self.maxRir(days(returnerPlain)) || Self.maxSets(days(returnerVeryLow)) > 2 {
                violations.append("\(label): Wiedereinsteiger + sehr niedrig doppelt reduziert (RIR \(Self.rirText(Self.maxRir(days(returnerVeryLow)))) statt \(Self.rirText(Self.maxRir(days(returnerPlain)))))")
            }
        }
        assertNoViolations("Dosierung ohne Mehrfachreduktion", violations, checked: checked)
    }

    func testGeneratedInputCarriesEveryOnboardingAnswer() throws {
        let s = Matrix.scenario(.hypertrophy, .beginner, days: 6, shape: Matrix.homeGym, track: .returner)
        let context = Matrix.context(s)
        let bands = Matrix.bandVariants[3].bands
        let generated = try XCTUnwrap(Self.generatedPlan(s, bands: bands, firstWeek: .veryEasy))
        let input = generated.input
        XCTAssertEqual(input.trainingGoal, .hypertrophy)
        XCTAssertEqual(input.experienceTrack, .returner)
        XCTAssertEqual(input.baselineBands, bands)
        XCTAssertEqual(input.firstWeekIntensity, .veryEasy)
        XCTAssertEqual(input.equipmentProfile, context.effectiveProfile, "der effektive Planungskontext, nicht die Legacy-Projektion")
        XCTAssertEqual(input.equipmentPreferences, context.builderEquipmentPreferences)
        XCTAssertFalse(input.usesFixedWeekdays)
        // P0: sechs freie Tage sind keine sechs harten Einheiten - ein Wiedereinsteiger bekommt drei harte Tage, die uebrigen
        // drei von sechs sind Aktive Erholung (vorher vier + zwei, siehe `WeeklyLoadPolicy.recommendedTrainingDays`).
        XCTAssertEqual(input.activeRecoveryDays, 3, "Wiedereinsteiger: 3 harte Tage, die uebrigen 3 von 6 sind Erholung")
        XCTAssertEqual(input.totalDaysPerWeek, 6)
        XCTAssertEqual(generated.trainingDayCount, WeeklyLoadPolicy.recommendedTrainingDays(track: .returner))
        XCTAssertEqual(generated.recoveryDayCount, 3)
    }

    /// Ohne Start-Check rechnet der erzeugte Plan mit `.conservative` - dieselbe Vorgabe wie der Plan-Builder.
    func testGeneratedPlanWithoutStartCheckUsesTheConservativeBands() throws {
        let s = Matrix.scenario(.hypertrophy, .beginner, days: 4, shape: Matrix.gymAssumption, track: .starter)
        let base = Matrix.request(s, Matrix.context(s))
        let request = OnboardingPlanRequest(
            goal: base.goal, track: base.track, days: base.days, environment: base.environment,
            equipmentContext: base.equipmentContext, confirmedLegacyEquipment: base.confirmedLegacyEquipment,
            enduranceModality: base.enduranceModality, sessionMinutes: nil, baselineBands: nil, firstWeekIntensity: nil
        )
        guard case let .generated(generated) = OnboardingPlanRecommender.generate(request) else {
            return XCTFail("Muskelaufbau, 4 Tage, Starter: erzeugter Plan erwartet")
        }
        XCTAssertEqual(generated.input.baselineBands, .conservative)
        XCTAssertEqual(generated.input.selections.map(\.sessionDurationMinutes), [OnboardingPlanRecommender.defaultSessionMinutes])
    }

    // MARK: - Der ganze Onboarding-Raum

    /// Sechs Ziele x 1-7 Tage x alle Erfahrungsstufen x 13 Ausstattungsprofile (x Ausdauerdisziplinen): jede Kombination
    /// bekommt entweder einen zielgerechten, ausstattungstreuen Plan - oder einen SICHTBAREN, aufloesbaren Konflikt.
    func testEveryOnboardingCombinationGetsAFittingPlanOrAResolvableConflict() {
        var violations: [String] = []
        var checked = 0
        var kindCounts: [String: Int] = [:]
        var resolvableConflicts = 0
        for shape in Matrix.extendedShapes {
            for goal in TrainingGoal.allCases {
                let modalities: [EnduranceModality?] = goal == .endurance || goal == .hybrid
                    ? EnduranceModality.allCases.map { Optional($0) } : [nil]
                for modality in modalities {
                    for track in ExperienceTrack.allCases {
                        for days in 1...7 {
                            let s = Matrix.scenario(goal, track.asExperienceLevel, days: days, shape: shape, track: track, modality: modality)
                            checked += 1
                            let outcome = Matrix.recommended(s)
                            kindCounts[outcome.kind.rawValue, default: 0] += 1
                            if outcome.kind == .conflict {
                                let problem = Self.conflictViolations(outcome)
                                if problem.isEmpty { resolvableConflicts += 1 }
                                violations += problem
                                continue
                            }
                            violations += Self.violations(of: outcome)
                        }
                    }
                }
            }
        }
        print("=== P0 Onboarding-Gesamtmatrix: " + kindCounts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
              + ", davon \(resolvableConflicts) sichtbare und aufloesbare Konflikte")
        XCTAssertEqual(kindCounts[Outcome.Kind.builder.rawValue] ?? 0, 0, "die Empfehlung nutzt nie den Builder-Pfad")
        XCTAssertGreaterThan(kindCounts[Outcome.Kind.generated.rawValue] ?? 0, 300, "der Generator-Weg wird wirklich durchlaufen")
        XCTAssertGreaterThan(kindCounts[Outcome.Kind.template.rawValue] ?? 0, 30, "der Vorlagen-Weg wird wirklich durchlaufen")
        assertNoViolations("P0 Gesamtmatrix", violations, checked: checked)
    }

    /// Start-Check-Stufen: dieselben Pruefungen mit "sehr niedrig", "hoch" und gemischten Baender fuer die drei
    /// Standard-Ausstattungen.
    func testEveryOnboardingCombinationHoldsForEveryBaselineBand() {
        var violations: [String] = []
        var checked = 0
        for shape in [Matrix.gymAssumption, Matrix.homeGym, Matrix.noEquipment] {
            for variant in Matrix.bandVariants {
                for goal in TrainingGoal.allCases {
                    for track in ExperienceTrack.allCases {
                        for days in 1...7 {
                            var s = Matrix.scenario(goal, track.asExperienceLevel, days: days, shape: shape, track: track)
                            s.bands = variant.bands
                            s.bandName = variant.name
                            checked += 1
                            let outcome = Matrix.recommended(s)
                            if outcome.kind == .conflict {
                                violations += Self.conflictViolations(outcome)
                            } else {
                                violations += Self.violations(of: outcome)
                            }
                        }
                    }
                }
            }
        }
        assertNoViolations("P0 Start-Check-Stufen", violations, checked: checked)
    }

    /// Ein Konflikt ist nur dann in Ordnung, wenn der Nutzer ihn SIEHT und aufloesen kann: zu wenige Tage -> eine
    /// Oberflaeche existiert, und die geforderte Tageszahl liefert einen Plan; kein Plan aus der Ausstattung -> auch der
    /// Plan-Builder findet keinen (sonst waere der Konflikt vermeidbar).
    private static func conflictViolations(_ outcome: Outcome) -> [String] {
        let s = outcome.scenario
        var found: [String] = []
        if outcome.limitations.isEmpty || outcome.limitations.contains(where: { $0.userSurface == nil }) {
            found.append("Konflikt ohne sichtbare Oberflaeche")
        }
        switch outcome.path {
        case "conflict:tooFewDays":
            guard let conflict = GoalDrivenPlanSelectionBuilder.distributionConflict(
                goal: s.goal, enduranceModality: s.modality, totalDaysPerWeek: s.days
            ) else { return found + ["tooFewDays, aber der Generator haette genug Tage"] }
            var raised = s
            raised.days = conflict.requiredDays
            let afterwards = Matrix.recommended(raised)
            if afterwards.kind == .conflict { found.append("auch mit \(conflict.requiredDays) Tagen kein Plan (Aufloesung wirkungslos)") }
        case "conflict:noExercises":
            let builder = Matrix.builderOutcome(s)
            let builderAlsoEmpty = builder.limitations.contains { $0.code == "emptyPool" }
                || builder.days.isEmpty || builder.days.contains { $0.exercises.isEmpty }
            if !builderAlsoEmpty { found.append("noExercises, obwohl der Plan-Builder einen Plan erzeugt") }
        default:
            found.append("unbekannter Konfliktpfad \(outcome.path)")
        }
        return found.map { "\(s.label) [\(outcome.path)]: \($0)" }
    }

    /// Auch alles, was der Nutzer in der Vorlagenliste sieht (nicht nur die Top-Empfehlung), passt zum Ziel und zur
    /// Erfahrung: Kraftziele ohne Lauftage, Starter/Wiedereinsteiger nur mit Anfaengervorlagen.
    func testEveryOfferedTemplateMatchesTheGoalAndTheExperience() {
        var violations: [String] = []
        var offered = 0
        for shape in [Matrix.gymAssumption, Matrix.homeGym, Matrix.noEquipment] {
            for goal in TrainingGoal.allCases {
                for track in ExperienceTrack.allCases {
                    for days in 1...7 {
                        let s = Matrix.scenario(goal, track.asExperienceLevel, days: days, shape: shape, track: track)
                        for outcome in Matrix.offeredOutcomes(s) {
                            offered += 1
                            let label = "\(s.label) [\(outcome.path)]"
                            violations += Self.goalFitViolations(outcome).map { "\(label): \($0)" }
                            if track != .experienced,
                               let template = ProgramTemplates.all.first(where: { "template:" + $0.id == outcome.path }),
                               !template.targetExperience.contains(.beginner) {
                                violations.append("\(label): Expertenplan fuer \(track.rawValue)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(offered, 40, "es werden wirklich Vorlagen angeboten")
        assertNoViolations("P0 angebotene Vorlagen", violations, checked: offered)
    }

    /// Die Zielpassung kommt aus dem INHALT der Vorlagen, nicht aus einem Blanko-Tag: jedes Ziel-Tag stimmt mit dem
    /// ueberein, was die Vorlage wirklich enthaelt, und keine Vorlage traegt alle Ziele (damit die Matrix gruen wird).
    func testCatalogGoalTagsMatchWhatTheTemplatesActuallyContain() {
        var violations: [String] = []
        for template in ProgramTemplates.all {
            let goals = Set(template.targetGoals)
            let sportDays = template.days.filter { Self.isSportDay($0) }
            let otherDays = template.days.filter { !Self.isSportDay($0) }
            if (goals.contains(.hypertrophy) || goals.contains(.strength)) && !sportDays.isEmpty {
                violations.append("\(template.id): Kraftziel-Tag, aber Ausdauertag(e) \(sportDays.map(\.name))")
            }
            if goals.contains(.hybrid) && (sportDays.isEmpty || otherDays.isEmpty) {
                violations.append("\(template.id): Hybrid-Tag, aber \(sportDays.count) Ausdauer- und \(otherDays.count) Krafttage")
            }
            if goals.contains(.endurance) && sportDays.isEmpty {
                violations.append("\(template.id): Ausdauer-Tag, aber kein Ausdauertag")
            }
            if goals.count >= TrainingGoal.allCases.count {
                violations.append("\(template.id): traegt alle \(goals.count) Ziele")
            }
        }
        assertNoViolations("Katalog: Ziel-Tags gegen Inhalt", violations, checked: ProgramTemplates.all.count)
    }

    /// Der gemeldete Fehler im Kleinen: der 4-Tage-Hybridplan (2 Kraft- + 2 Lauftage) wurde Muskelaufbau, Maximalkraft
    /// und funktionellem Training angeboten, weil sein `.hybrid`-Tag ohne Inhaltspruefung als "passt" galt.
    func testHybridBeginnerIsOnlyOfferedForGoalsThatWantTheRuns() {
        let hybridBeginner = Self.template("hybrid_beginner")
        XCTAssertFalse(PlanMatchmaker.goalCompatible(.hypertrophy, with: hybridBeginner))
        XCTAssertFalse(PlanMatchmaker.goalCompatible(.strength, with: hybridBeginner))
        XCTAssertFalse(PlanMatchmaker.goalCompatible(.functional, with: hybridBeginner))
        XCTAssertFalse(PlanMatchmaker.goalCompatible(.weightLoss, with: hybridBeginner))
        XCTAssertTrue(PlanMatchmaker.goalCompatible(.hybrid, with: hybridBeginner))
        // ... und ein reiner Kraftplan bleibt fuer die Kraftziele zulaessig.
        XCTAssertTrue(PlanMatchmaker.goalCompatible(.strength, with: Self.template("powerlifting_5x5")))
        XCTAssertTrue(PlanMatchmaker.goalCompatible(.hypertrophy, with: Self.template("full_body")))
    }

    private static func template(_ id: String) -> ProgramTemplate {
        guard let template = ProgramTemplates.all.first(where: { $0.id == id }) else {
            preconditionFailure("Vorlage \(id) fehlt im Katalog")
        }
        return template
    }

    // MARK: - Wochenlast-Regel

    func testWeeklyLoadPolicyRecommendsFewHardDaysAndFillsTheRestWithRecovery() {
        XCTAssertEqual(WeeklyLoadPolicy.recommendedTrainingDays(track: .starter), 3)
        XCTAssertEqual(WeeklyLoadPolicy.recommendedTrainingDays(track: .returner), 3)
        XCTAssertEqual(WeeklyLoadPolicy.recommendedTrainingDays(track: .experienced), 6)
        XCTAssertEqual(WeeklyLoadPolicy.recommendedTrainingDays(track: nil), 6, "unbekannter Verlauf gilt wie bisher als erfahren")
        XCTAssertEqual(WeeklyLoadPolicy.maxTrainingDays(track: .starter), 4, "vier harte Tage nur mit Bestaetigung")
        XCTAssertEqual(WeeklyLoadPolicy.maxTrainingDays(track: .returner), 4)
        XCTAssertEqual(WeeklyLoadPolicy.maxTrainingDays(track: .experienced), 6, "sieben harte Einheiten sind nie Standard")
        XCTAssertEqual(WeeklyLoadPolicy.maxTrainingDays(track: nil), 6)
        let tracks: [ExperienceTrack?] = [nil, .starter, .returner, .experienced]
        for track in tracks {
            for useMaximum in [false, true] {
                let cap = useMaximum ? WeeklyLoadPolicy.maxTrainingDays(track: track) : WeeklyLoadPolicy.recommendedTrainingDays(track: track)
                for days in 1...7 {
                    let shape = WeeklyLoadPolicy.shape(
                        goal: .hypertrophy, enduranceModality: nil, totalDaysPerWeek: days, sessionDurationMinutes: 45,
                        experience: .beginner, equipmentPreferences: [.bodyweight], track: track, useMaximumTrainingDays: useMaximum
                    )
                    let label = "\(String(describing: track)) \(days) Tage\(useMaximum ? " (Hoechstzahl)" : "")"
                    let hard = shape.selections.reduce(0) { $0 + $1.daysPerWeek }
                    XCTAssertEqual(hard, min(days, cap), "\(label): harte Tage")
                    XCTAssertEqual(shape.activeRecoveryDays, days > cap ? days - cap : nil, "\(label): Erholungstage")
                }
            }
        }
    }

    /// Eine Abweichung (weniger harte Tage als freie Tage) gibt es nur dort, wo die Empfehlung unter den freien Tagen
    /// liegt - nur dann erklaert und bestaetigt die Oberflaeche. Die Alternative gibt es nur, wenn die Hoechstzahl hoeher ist.
    func testFrequencyDeviationIsReportedOnlyWhereTheRecommendationIsBelowTheFreeDays() throws {
        for track in [ExperienceTrack.starter, .returner] {
            for days in 1...3 { XCTAssertNil(WeeklyLoadPolicy.deviation(available: days, track: track), "\(track) \(days) Tage") }
            for days in 4...7 {
                let deviation = try XCTUnwrap(WeeklyLoadPolicy.deviation(available: days, track: track), "\(track) \(days) Tage")
                XCTAssertEqual(deviation.recommendedTrainingDays, 3)
                XCTAssertEqual(deviation.lightDays, days - 3)
                XCTAssertEqual(deviation.maximumChoice, 4)
                XCTAssertTrue(deviation.canRaise, "vier harte Tage sind bei passender Dosierung eine bestaetigbare Alternative")
            }
        }
        for track in [ExperienceTrack.experienced, nil] {
            for days in 1...6 { XCTAssertNil(WeeklyLoadPolicy.deviation(available: days, track: track), "\(String(describing: track)) \(days) Tage") }
            let seven = try XCTUnwrap(WeeklyLoadPolicy.deviation(available: 7, track: track))
            XCTAssertEqual(seven.recommendedTrainingDays, 6)
            XCTAssertEqual(seven.lightDays, 1)
            XCTAssertFalse(seven.canRaise, "sieben harte Einheiten gibt es auch mit Bestaetigung nicht")
        }
    }

    /// Der Vorlagenkatalog wird fuer die harten Tage gefragt (Einsteiger/Wiedereinsteiger), nie nach einer Vierer-Vorlage,
    /// solange der Nutzer die Hoechstzahl nicht bestaetigt hat; Erfahrene bleiben bei ihren freien Tagen.
    func testCatalogIsAskedForTheHardDaysOfStartersAndForTheFreeDaysOfExperienced() {
        func request(_ track: ExperienceTrack, days: Int, maximum: Bool = false) -> OnboardingPlanRequest {
            var s = Matrix.scenario(.hypertrophy, track.asExperienceLevel, days: days, shape: Matrix.gymAssumption, track: track)
            s.useMaximumTrainingDays = maximum
            return Matrix.request(s, Matrix.context(s))
        }
        for track in [ExperienceTrack.starter, .returner] {
            XCTAssertEqual(request(track, days: 2).quizAnswers.preferredDays, 2)
            XCTAssertEqual(request(track, days: 3).quizAnswers.preferredDays, 3)
            for days in 4...7 {
                XCTAssertEqual(request(track, days: days).quizAnswers.preferredDays, 3, "\(track) \(days) Tage: drei harte Tage")
                XCTAssertEqual(request(track, days: days, maximum: true).quizAnswers.preferredDays, 4, "\(track) \(days) Tage mit Hoechstzahl")
                XCTAssertEqual(request(track, days: days).frequencyDeviation?.availableDays, days)
            }
            XCTAssertNil(request(track, days: 3).frequencyDeviation)
        }
        XCTAssertEqual(request(.experienced, days: 7).quizAnswers.preferredDays, 7, "der 7-Tage-Katalogplan enthaelt seinen Erholungstag")
        XCTAssertEqual(request(.experienced, days: 7).trainingDays, 6)
        XCTAssertEqual(request(.experienced, days: 5).quizAnswers.preferredDays, 5)

        // Muskelaufbau, Anfaenger, fuenf freie Tage: kuratierte Dreitage-Vorlage statt Hybrid- oder Vierer-Vorlage.
        guard case let .template(ranked) = OnboardingPlanRecommender.recommend(request(.starter, days: 5)) else {
            return XCTFail("fuer drei harte Tage gibt es eine passende Vorlage")
        }
        XCTAssertTrue(ranked.templates.allSatisfy { $0.daysPerWeek == 3 }, "angeboten: \(ranked.templates.map(\.id))")
    }

    func testActiveRecoveryLayoutSpreadsRecoveryBetweenHardDays() {
        var violations: [String] = []
        for training in 1...7 {
            for recovery in 0...6 {
                let slots = ActiveRecoveryDay.layout(trainingDays: training, recoveryDays: recovery)
                let label = "\(training) hart + \(recovery) Erholung"
                if slots.count != training + recovery { violations.append("\(label): \(slots.count) Plaetze") }
                let order = slots.compactMap { slot -> Int? in
                    if case let .training(index) = slot { return index } else { return nil }
                }
                if order != Array(0..<training) { violations.append("\(label): Reihenfolge der harten Tage \(order)") }
                if slots.first != .training(0) { violations.append("\(label): beginnt nicht mit einem harten Tag") }
                if recovery == 0, slots.contains(.recovery) { violations.append("\(label): Erholung ohne Erholungstage") }

                let separators = min(recovery, training - 1)
                var runs: [Int] = []
                var current = 0
                for slot in slots {
                    if case .training = slot { current += 1 } else if current > 0 { runs.append(current); current = 0 }
                }
                if current > 0 { runs.append(current) }
                if runs.count != separators + 1 { violations.append("\(label): \(runs.count) Bloecke statt \(separators + 1)") }
                if let longest = runs.max(), let shortest = runs.min(), longest - shortest > 1 {
                    violations.append("\(label): ungleichmaessige Bloecke \(runs)")
                }
                // Zwischen den harten Tagen nie zwei Erholungstage hintereinander; ueberzaehlige stehen am Ende.
                if let lastTraining = slots.lastIndex(where: { $0 != .recovery }) {
                    for index in 0..<lastTraining where slots[index] == .recovery && slots[index + 1] == .recovery {
                        violations.append("\(label): zwei Erholungstage hintereinander bei \(index)")
                    }
                    if slots[(lastTraining + 1)...].contains(where: { $0 != .recovery }) {
                        violations.append("\(label): harter Tag nach dem letzten harten Tag")
                    }
                }
            }
        }
        assertNoViolations("Erholungstage-Verteilung", violations, checked: 7 * 7)
    }

    func testStarterWithMoreFreeDaysThanRecommendedGetsThreeHardDaysAndRecoveryBetween() throws {
        let expectedLayouts: [Int: String] = [4: "HHRH", 5: "HRHRH", 6: "HRHRHR", 7: "HRHRHRR"]
        for (days, layout) in expectedLayouts.sorted(by: { $0.key < $1.key }) {
            let s = Matrix.scenario(.hypertrophy, .beginner, days: days, shape: Matrix.gymAssumption, track: .starter)
            guard case let .generated(generated) = OnboardingPlanRecommender.generate(Matrix.request(s, Matrix.context(s))) else {
                XCTFail("\(days) Tage Starter: erzeugter Plan erwartet"); continue
            }
            let planDays = generated.result.days.map(\.spec)
            XCTAssertEqual(generated.trainingDayCount, 3, "\(days) Tage: harte Tage")
            XCTAssertEqual(generated.recoveryDayCount, days - 3)
            XCTAssertEqual(planDays.map { ActiveRecoveryDay.isRecoveryDay($0) ? "R" : "H" }.joined(), layout, "\(days) Tage: Wochenstruktur")
            XCTAssertEqual(planDays.map(\.sequenceIndex), Array(1...days), "fortlaufende Reihenfolge")
        }
    }

    // MARK: - Abwaertskompatibilitaet

    func testGeneratorInputWithoutRecoveryDaysDecodesLikeBefore() throws {
        let selection = PlanGeneratorTypeSelection(kind: .bodyweight, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .beginner)
        let legacy = PlanGeneratorInput(selections: [selection], equipmentPreferences: [.bodyweight], usesFixedWeekdays: false)
        let data = try JSONEncoder().encode(legacy)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["activeRecoveryDays"], "ohne Erholungstage steht der Schluessel nicht im gespeicherten Input")
        let decoded = try JSONDecoder().decode(PlanGeneratorInput.self, from: data)
        XCTAssertNil(decoded.activeRecoveryDays)
        XCTAssertEqual(decoded.totalDaysPerWeek, 3)
        XCTAssertEqual(decoded, legacy)

        let withRecovery = PlanGeneratorInput(
            selections: [selection], equipmentPreferences: [.bodyweight], usesFixedWeekdays: false, activeRecoveryDays: 2
        )
        let roundTrip = try JSONDecoder().decode(PlanGeneratorInput.self, from: try JSONEncoder().encode(withRecovery))
        XCTAssertEqual(roundTrip.activeRecoveryDays, 2)
        XCTAssertEqual(roundTrip.totalDaysPerWeek, 5)
        XCTAssertEqual(roundTrip, withRecovery)
        // Die Auffrischungs-Kopien (Neu rechnen, Equipment-/Baseline-Wechsel) verlieren die Erholungstage nicht.
        XCTAssertEqual(withRecovery.refreshing(baselineBands: .conservative, experienceTrack: .starter).activeRecoveryDays, 2)
        XCTAssertEqual(withRecovery.withBaselineBands(.conservative).activeRecoveryDays, 2)
        XCTAssertEqual(withRecovery.withEquipmentProfile(.gymFull).activeRecoveryDays, 2)
    }

    func testRecoveryDayIsRecognisedOnlyByItsOwnKeyAndType() {
        let recovery = ActiveRecoveryDay.spec(sequenceIndex: 3)
        XCTAssertTrue(ActiveRecoveryDay.isRecoveryDay(recovery))
        XCTAssertEqual(recovery.exercises.count, 3)
        XCTAssertTrue(recovery.exercises.allSatisfy { $0.sets <= 3 && $0.targetRir >= 3 })
        let customNamedLikeIt = DaySpec(name: ActiveRecoveryDay.name, localizationKey: nil, type: .custom, sequenceIndex: 1, exercises: recovery.exercises)
        XCTAssertFalse(ActiveRecoveryDay.isRecoveryDay(customNamedLikeIt), "ein eigener Tag gleichen Namens ist kein Erholungstag")
        let sameKeyOtherType = DaySpec(
            name: "Push", localizationKey: ActiveRecoveryDay.localizationKey, type: .push, sequenceIndex: 1, exercises: recovery.exercises
        )
        XCTAssertFalse(ActiveRecoveryDay.isRecoveryDay(sameKeyOtherType))
    }

    /// Review GE1-10: die Erholungstage wechseln den Inhalt, nach gemeldeten Beschwerden ohne Ausfallschritte.
    func testRecoveryDaysAlternateAndSkipLungesAfterComplaints() {
        let selection = PlanGeneratorTypeSelection(
            kind: .bodyweight, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .beginner)
        func recoveryDays(_ safety: SafetyStatus?) -> [[String]] {
            PlanGenerator.generate(from: PlanGeneratorInput(
                selections: [selection], equipmentPreferences: [.bodyweight], usesFixedWeekdays: false,
                baselineSafetyStatus: safety, activeRecoveryDays: 4
            )).days.map(\.spec).filter(ActiveRecoveryDay.isRecoveryDay).map { $0.exercises.map(\.name) }
        }
        let clear = recoveryDays(nil)
        XCTAssertEqual(clear.count, 4)
        XCTAssertEqual(Set(clear).count, 2, "\(clear)")
        XCTAssertNotEqual(clear.first, clear.dropFirst().first, "\(clear)")
        XCTAssertFalse(recoveryDays(.flagged).flatMap { $0 }.contains("Bodyweight Lunges"))
        var noEquipment = UserEquipmentProfile()
        noEquipment.confirmRemainingAsUnavailable()
        for name in Set(clear.flatMap { $0 }) {
            let entry = ExerciseLibraryData.byName[name]
            XCTAssertEqual(entry?.difficultyLevel, .beginner, name)
            XCTAssertEqual(entry?.equipmentRequirement?.evaluate(against: noEquipment).isSatisfied, true, name)
        }
    }

    // MARK: - Analyzer: Erholungstage

    func testAnalyzerFlagsRecoveryDayDefects() throws {
        let s = Matrix.scenario(.hypertrophy, .beginner, days: 6, shape: Matrix.gymAssumption, track: .starter)
        guard let generated = Self.generatedPlan(s) else { return XCTFail("Muskelaufbau, 6 Tage, Starter: erzeugter Plan erwartet") }
        XCTAssertEqual(generated.recoveryDayCount, 3, "6 freie Tage = 3 harte + 3 Erholung (WeeklyLoadPolicy.recommendedTrainingDays)")
        XCTAssertTrue(PlanQualityAnalyzer.analyze(generated.result, input: generated.input).issues.isEmpty, "der erzeugte Plan ist ohne Befund")

        func replacingFirstRecoveryDay(with spec: DaySpec?) -> PlanGenerator.Result {
            var days = generated.result.days
            let index = days.firstIndex { ActiveRecoveryDay.isRecoveryDay($0.spec) }!
            if let spec {
                days[index] = PlanGenerator.Result.GeneratedDay(spec: spec, loadLevel: .easy)
            } else {
                days.remove(at: index)
            }
            return PlanGenerator.Result(days: days, explanationKey: generated.result.explanationKey)
        }
        func codes(_ result: PlanGenerator.Result) -> Set<String> {
            Set(PlanQualityAnalyzer.analyze(result, input: generated.input).issues.map(\.code))
        }

        let tooHard = DaySpec(
            name: ActiveRecoveryDay.name, localizationKey: ActiveRecoveryDay.localizationKey, type: .custom, sequenceIndex: 3,
            exercises: [ExerciseSpec(name: "Bodyweight Squat", sets: 5, repsMin: 8, repsMax: 10, restSeconds: 60, targetRir: 1)]
        )
        XCTAssertTrue(codes(replacingFirstRecoveryDay(with: tooHard)).contains("recoveryDayTooHard"))
        XCTAssertTrue(codes(replacingFirstRecoveryDay(with: nil)).contains("recoveryDayCountMismatch"))
        let unknown = DaySpec(
            name: ActiveRecoveryDay.name, localizationKey: ActiveRecoveryDay.localizationKey, type: .custom, sequenceIndex: 3,
            exercises: [ExerciseSpec(name: "Erfundene Uebung", sets: 2, repsMin: 10, repsMax: 12, restSeconds: 60, targetRir: 4)]
        )
        XCTAssertTrue(codes(replacingFirstRecoveryDay(with: unknown)).contains("unknownExercise"))
    }

    // MARK: - Verdrahtung der App (Quelltext-Pruefung, wie bei den uebrigen Onboarding-Verdrahtungstests)

    private static func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: "\(file)")
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    /// Das Onboarding fragt EXAKT die Funktion, die auch die Testmatrix fragt - mit allen Antworten, ohne zweiten
    /// Matcher-Aufruf, und jedes der drei Ergebnisse hat eine Oberflaeche und einen Abschluss.
    func testOnboardingViewUsesTheSharedRecommendationPathForEveryOutcome() throws {
        let view = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        XCTAssertTrue(view.contains("OnboardingPlanRecommender.recommend(planRequest)"), "die produktive Empfehlung")
        XCTAssertTrue(view.contains("OnboardingPlanRecommender.rankedTemplates(for: planRequest)"), "dieselbe Rangliste")
        XCTAssertFalse(view.contains("PlanMatchmaker.rankPlansDetailed("), "kein zweiter Matcher-Aufruf mit anderen Argumenten")
        XCTAssertFalse(view.contains("rankedPlanResult.isFallback && rankedTemplates.isEmpty"), "kein stummer Builder-Knopf als Ersatz fuer einen Plan")

        guard let request = view.range(of: "private var planRequest: OnboardingPlanRequest {") else {
            return XCTFail("planRequest nicht gefunden")
        }
        let body = String(view[request.lowerBound...].prefix(900))
        for answer in [
            "goal: trainingGoal", "track: resolvedExperienceTrack", "days: weeklyGoal", "environment: environment",
            "equipmentContext: equipmentPlanningContext", "confirmedLegacyEquipment: derivedLegacyEquipment",
            "enduranceModality: enduranceModality", "baselineBands: baselineAssessmentResult.map",
            "firstWeekIntensity: onboardingFirstWeekIntensity"
        ] {
            XCTAssertTrue(body.contains(answer), "planRequest muss \(answer) tragen (keine Antwort doppelt erfragen oder verlieren)")
        }

        // Jedes Ergebnis hat eine sichtbare Oberflaeche.
        XCTAssertTrue(view.contains("case .generated(let generated):"))
        XCTAssertTrue(view.contains("generatedPlanSection(generated)"))
        XCTAssertTrue(view.contains("case .conflict(let conflict):"))
        XCTAssertTrue(view.contains("planConflictSection(conflict)"))
        XCTAssertTrue(view.contains("onboarding.plan.conflict.tooFewDays"))
        XCTAssertTrue(view.contains("onboarding.plan.conflict.raiseDays"))
        XCTAssertTrue(view.contains("onboarding.plan.conflict.changeGoal"))
        // Kein stilles Ende ohne Plan, aber bewusstes Ueberspringen bleibt moeglich.
        XCTAssertTrue(view.contains("return !hasUnresolvedPlanConflict"))
        XCTAssertTrue(view.contains("onboarding.plan.skip.title"))
        XCTAssertTrue(view.contains("planSkipped"))
        // Abschluss: der erzeugte Plan wird 1:1 uebernommen (dasselbe Paar, das die Karte zeigt).
        XCTAssertTrue(view.contains("self.customPlanInput ?? generatedRecommendation?.input"))
        XCTAssertTrue(view.contains("self.customPlanResult ?? generatedRecommendation?.result"))
        // "Ansehen & anpassen" oeffnet den Builder direkt im Ergebnis - als Sheet-Item, damit der erste Tipp es trifft.
        XCTAssertTrue(view.contains("planBuilderEntry = .atResult"))
        XCTAssertTrue(view.contains("startAtResult: entry == .atResult"))

        let builder = try Self.source("Sources/DeltiqUI/Workout/PlanBuilderView.swift")
        XCTAssertTrue(builder.contains("startAtResult: Bool = false"))
        XCTAssertTrue(builder.contains("WeeklyLoadPolicy.shape("), "der Builder rechnet dieselbe Wochenlast-Regel wie die Empfehlung")
        XCTAssertTrue(builder.contains("activeRecoveryDays: recoveryDays"))
        XCTAssertTrue(
            try Self.source("Sources/DeltiqData/PlanGeneratorInstantiator.swift").contains("input.stampingEquipmentProfile(equipmentProfile)"),
            "das gespeicherte generatorInput ist eine Kopie des Inputs samt Erholungstagen und Schwerpunkt, kein feldweiser Neuaufbau"
        )
    }

    /// Alle neuen Texte existieren in DE/EN/TR; die Platzhalter passen zu den `String(format:)`-Aufrufen der Karte.
    func testNewOnboardingTextsExistInAllThreeLanguagesWithMatchingPlaceholders() throws {
        let catalog = try Self.source("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        let placeholders: [String: Int] = [
            "planBuilder.result.explanation.recovery": 0, "onboarding.plan.generated.title": 0,
            "onboarding.plan.generated.subtitle": 0, "onboarding.plan.generated.recovery": 1,
            "onboarding.plan.generated.review": 0, "onboarding.plan.generated.footnote": 0,
            "onboarding.plan.conflict.tooFewDays": 2, "onboarding.plan.conflict.raiseDays": 1,
            "onboarding.plan.conflict.changeGoal": 0, "onboarding.plan.conflict.noExercises": 0,
            "onboarding.plan.skip.title": 0, "onboarding.plan.skip.subtitle": 0
        ]
        for (key, expected) in placeholders.sorted(by: { $0.key < $1.key }) {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], "\(key) fehlt im Katalog")
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], "\(key): keine Uebersetzungen")
            for language in ["de", "en", "tr"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = try XCTUnwrap(unit?["value"] as? String, "\(key): \(language) fehlt")
                XCTAssertFalse(value.isEmpty, "\(key): \(language) leer")
                XCTAssertEqual(value.components(separatedBy: "%").count - 1, expected, "\(key) [\(language)]: Platzhalteranzahl in '\(value)'")
            }
        }
    }
}
