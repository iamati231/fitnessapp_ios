import Foundation
import XCTest
@testable import DeltiqCore

/// Phase 1 des Entwurfs "Plan-Erstellung aus fuenf Eingaben"
/// (docs/superpowers/specs/2026-12-11-plan-erstellung-fuenf-eingaben-design.md): Messbericht, wo Einsteiger und
/// Erfahrene heute denselben Plan bekommen. Kein Produktcode, kein Verhalten - jede Berichtszeile beginnt mit
/// `ERFAHRUNG-BERICHT` und ist im CI-Log per `grep` zu finden.
final class PlanExperienceReportTests: XCTestCase {

    typealias Matrix = OnboardingPlanMatrixTests

    /// Eine Zelle der Grundmatrix: Ort (Standardausstattung) x Tage x Ziel. Der Erfahrungs-Track kommt pro Lauf dazu.
    struct Cell {
        let shape: Matrix.Shape
        let days: Int
        let goal: TrainingGoal
        /// Ohne Leerzeichen, damit eine Berichtszeile je Leerzeichen in Felder zerfaellt.
        var key: String { "\(goal.rawValue)/\(shape.environment.rawValue)/\(days)d" }
    }

    /// Welche Vorlagenliste der Matchmaker sieht. `current` = der Katalog, wie die App ihn heute ausliefert.
    /// Die Varianten sind Was-waere-wenn-Laeufe fuer die Tore des Entwurfs, ohne Produktaenderung.
    enum Variant: String, CaseIterable {
        case current
        /// `full_body_2x` traegt nur Mittel/Fortgeschritten (Tor 1, Option a).
        case v1
        /// Wie `v1`, dazu bekommen Einsteiger und Wiedereinsteiger nur Vorlagen des eigenen Ortes (Tor 1, Option b).
        case v2
        /// Erfahrene bekommen keine Vorlage, die fast nur aus Einsteiger-Uebungen besteht (Tor 2, hart).
        case v3
    }

    /// Praefix jeder Berichtszeile.
    static let tag = "ERFAHRUNG-BERICHT"

    /// 7 Tage x 6 Ziele x 3 Orte = 126 Zellen, in der Reihenfolge der Grundmatrix.
    static func cells() -> [Cell] {
        var result: [Cell] = []
        for days in 1...7 {
            for goal in TrainingGoal.allCases {
                for environment in EnvironmentType.allCases {
                    result.append(Cell(shape: Matrix.baseShape(for: environment), days: days, goal: goal))
                }
            }
        }
        return result
    }

    static func scenario(_ cell: Cell, _ track: ExperienceTrack) -> Matrix.Scenario {
        Matrix.scenario(cell.goal, track.asExperienceLevel, days: cell.days, shape: cell.shape, track: track)
    }

    static func request(_ cell: Cell, _ track: ExperienceTrack) -> OnboardingPlanRequest {
        let scenario = scenario(cell, track)
        return Matrix.request(scenario, Matrix.context(scenario))
    }

    /// Die Vorlagenliste, die der Matchmaker in dieser Variante fuer diese Anfrage sieht.
    static func templates(for variant: Variant, request: OnboardingPlanRequest) -> [ProgramTemplate] {
        let retagged = ProgramTemplates.all.map {
            $0.id == "full_body_2x" ? $0.withTargetExperience([.intermediate, .advanced]) : $0
        }
        // `nil` heisst im Produkt "Verlauf noch nicht beantwortet" und gilt als erfahren.
        let track = request.track ?? .experienced
        switch variant {
        case .current:
            return ProgramTemplates.all
        case .v1:
            return retagged
        case .v2:
            return track == .experienced ? retagged : retagged.filter { $0.targetEnvironment == request.environment }
        case .v3:
            guard track == .experienced else { return ProgramTemplates.all }
            return ProgramTemplates.all.filter { contentShares($0.days).beginner < beginnerContentThreshold }
        }
    }

    /// Bildet `OnboardingPlanRecommender.recommend` nach, mit der Vorlagenliste der Variante: erster Treffer des
    /// Matchmakers, sonst der erzeugte Plan, sonst der sichtbare Konflikt. Beschriftungen wie `Matrix.Outcome.path`.
    static func path(_ cell: Cell, _ track: ExperienceTrack, _ variant: Variant) -> String {
        let request = request(cell, track)
        let ranked = PlanMatchmaker.rankPlansDetailed(
            for: request.quizAnswers, templates: templates(for: variant, request: request), experienceTrack: request.track
        )
        if let first = ranked.templates.first { return "template:" + first.id }
        switch OnboardingPlanRecommender.generate(request) {
        case .generated:
            return "generated"
        case .conflict(.tooFewDays):
            return "conflict:tooFewDays"
        case .conflict(.noExercises):
            return "conflict:noExercises"
        case .template:
            XCTFail("generate() liefert nie eine Vorlage: \(cell.key)/\(track.rawValue)")
            return "template:unexpected"
        }
    }

    /// Anteile der Uebungen eines Planes nach `difficultyLevel` aus der Bibliothek. Namen, die die Bibliothek nicht
    /// kennt, zaehlen als `unknown` (nicht als Einsteiger); ohne Uebungen sind alle Anteile 0.
    struct ContentShares {
        var beginner = 0.0
        var intermediate = 0.0
        var advanced = 0.0
        var unknown = 0.0
    }

    /// Einsteiger-Zelle ist auffaellig ab diesem Anteil Uebungen ueber Einsteiger-Niveau (Call des Umsetzungsplans).
    static let aboveBeginnerThreshold = 0.5
    /// Erfahren-Zelle ist auffaellig ab diesem Anteil reiner Einsteiger-Uebungen (Call des Umsetzungsplans).
    static let beginnerContentThreshold = 0.8

    static func contentShares(_ days: [DaySpec]) -> ContentShares {
        let names = days.flatMap { $0.exercises.map(\.name) }
        guard !names.isEmpty else { return ContentShares() }
        var counts = ContentShares()
        for name in names {
            switch ExerciseLibraryData.byName[name]?.difficultyLevel {
            case .beginner?: counts.beginner += 1
            case .intermediate?: counts.intermediate += 1
            case .advanced?: counts.advanced += 1
            case nil: counts.unknown += 1
            }
        }
        let total = Double(names.count)
        return ContentShares(
            beginner: counts.beginner / total, intermediate: counts.intermediate / total,
            advanced: counts.advanced / total, unknown: counts.unknown / total
        )
    }

    /// Die Vorlage hinter einem `template:<id>`-Pfad.
    static func template(for path: String) -> ProgramTemplate? {
        guard path.hasPrefix("template:") else { return nil }
        let id = String(path.dropFirst("template:".count))
        return ProgramTemplates.all.first { $0.id == id }
    }

    /// Vorlagen-ID -> Anzahl Zellen als Top-1 je Track (Katalog wie ausgeliefert).
    static func top1Templates() -> [String: [ExperienceTrack: Int]] {
        var result: [String: [ExperienceTrack: Int]] = [:]
        for cell in cells() {
            for track in ExperienceTrack.allCases {
                guard let top = template(for: path(cell, track, .current)) else { continue }
                result[top.id, default: [:]][track, default: 0] += 1
            }
        }
        return result
    }

    /// Urteil des Qualitaetspruefers fuer den erzeugten Plan einer Zelle, die Codes seiner Einschraenkungen und die
    /// Uebungen seines ersten Tages (mit `;` getrennt). Der erzeugte Plan haengt nicht von der Vorlagenliste ab,
    /// gilt also fuer jede Variante.
    static func generatedVerdict(
        _ cell: Cell, _ track: ExperienceTrack
    ) -> (verdict: PlanQualityReport.Verdict, limits: [String], firstDay: String) {
        guard case let .generated(generated) = OnboardingPlanRecommender.generate(request(cell, track)) else {
            return (.fail, [], "kein erzeugter Plan")
        }
        let report = PlanQualityAnalyzer.analyze(generated.result, input: generated.input)
        let firstDay = generated.result.days.first?.spec.exercises.map(\.name) ?? []
        return (report.verdict, report.limitations.map(\.code), firstDay.joined(separator: ";"))
    }

    /// Ab diesem Anteil getauschter Uebungen einer Top-1-Vorlage bei einem realen Start-Check-Band lohnt Phase 4
    /// (Ausloeser aus dem Entwurf: mehr als ein Drittel).
    static let phase4Threshold = 1.0 / 3.0

    /// Je Tag (gleicher Index): die Uebungen aus `before`, die in `after` keine 1:1-Entsprechung nach Namen haben.
    /// Multimenge, weil Zeitformat-Tage gleichnamige Paare enthalten; entfernte Uebungen zaehlen mit.
    static func swappedCount(before: [DaySpec], after: [DaySpec]) -> Int {
        var count = 0
        for (index, day) in before.enumerated() {
            var remaining = after.indices.contains(index) ? after[index].exercises.map(\.name) : []
            for exercise in day.exercises {
                if let match = remaining.firstIndex(of: exercise.name) {
                    remaining.remove(at: match)
                } else {
                    count += 1
                }
            }
        }
        return count
    }

    /// Anteil der Uebungen einer Vorlage, die der Start-Check mit `bands` austauscht oder entfernt. Aufgeloest wie
    /// `Matrix.resolvedOutcome`: Standardort der Vorlage, erstes Ziel der Vorlage, Einsteiger-Track.
    static func swapShare(_ template: ProgramTemplate, bands: BaselineBands) -> Double {
        let goal = template.targetGoals.first ?? .functional
        let s = Matrix.scenario(
            goal, .beginner, days: template.daysPerWeek, shape: Matrix.baseShape(for: template.targetEnvironment)
        )
        let resolved = PlanSelectionResolver.resolve(
            template: template, profile: Matrix.context(s).effectiveProfile,
            context: SubstitutionContext(goal: s.goal, experienceTrack: s.track)
        )
        let total = resolved.days.reduce(0) { $0 + $1.exercises.count }
        guard total > 0 else { return 0 }
        let swapped = swappedCount(before: resolved.days, after: resolved.withBaselineSubstitution(bands: bands).days)
        return Double(swapped) / Double(total)
    }

    /// Eine Berichtszeile im CI-Log. Sofort geleert: `print` puffert block-weise, XCTest schreibt ungepuffert, sonst
    /// landen Testzeilen mitten in einer Berichtszeile und deren Rest verliert die Kennung.
    static func report(_ line: String) {
        print("\(tag) \(line)")
        fflush(stdout)
    }

    /// Meldung der gepinnten Kernzahlen: eine Katalogaenderung soll den Bericht neu lesen lassen, nicht still durchlaufen.
    static let pinMessage = "Messbericht-Zahl geaendert: Bericht neu lesen und die Zahl bewusst anpassen (Entwurf 2026-12-11, Tore 1 bis 4)"

    static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded()))%"
    }

    func testHarnessPathEqualsProductionRecommendationInEveryRun() {
        let cells = Self.cells()
        XCTAssertEqual(cells.count, 126, "7 Tage x 6 Ziele x 3 Orte")
        for cell in cells {
            for track in ExperienceTrack.allCases {
                XCTAssertEqual(
                    Self.path(cell, track, .current), Matrix.recommended(Self.scenario(cell, track)).path,
                    "\(cell.key)/\(track.rawValue)"
                )
            }
        }
    }

    func testContentSharesCountUnknownNamesSeparatelyAndSumToOne() throws {
        let beginnerNames = ExerciseLibraryData.all.filter { $0.difficultyLevel == .beginner }.prefix(2).map(\.name)
        let advancedName = try XCTUnwrap(ExerciseLibraryData.all.first { $0.difficultyLevel == .advanced }?.name)
        XCTAssertEqual(beginnerNames.count, 2)
        let day = DaySpec(name: "Test", type: .fullBody, sequenceIndex: 1, exercises:
            (beginnerNames + [advancedName, "Unbekannte Uebung"]).map { ExerciseSpec(name: $0, sets: 3, repsMin: 8, repsMax: 12) })

        let shares = Self.contentShares([day])
        XCTAssertEqual(shares.beginner, 0.5, accuracy: 1e-9)
        XCTAssertEqual(shares.intermediate, 0, accuracy: 1e-9)
        XCTAssertEqual(shares.advanced, 0.25, accuracy: 1e-9)
        XCTAssertEqual(shares.unknown, 0.25, accuracy: 1e-9)

        // Leere Eingabe und ein Tag ohne Uebungen: alle Anteile 0 (kein NaN aus 0/0).
        let emptyDay = DaySpec(name: "Leer", type: .fullBody, sequenceIndex: 1, exercises: [])
        for empty in [Self.contentShares([]), Self.contentShares([emptyDay])] {
            for value in [empty.beginner, empty.intermediate, empty.advanced, empty.unknown] {
                XCTAssertEqual(value, 0, accuracy: 1e-9)
            }
        }
    }

    // MARK: - Bericht (druckt Zeilen; gepinnt sind nur die fuenf Kernzahlen, die Tabellen stehen im Messbericht)

    func testReportSameTemplateForBeginnersAndExperienced() {
        var lines: [String] = []
        for cell in Self.cells() {
            let starter = Self.path(cell, .starter, .current)
            guard let top = Self.template(for: starter), starter == Self.path(cell, .experienced, .current) else { continue }
            lines.append("\(cell.key) \(top.id)")
        }
        Self.report("gleiche-vorlage anzahl=\(lines.count)")
        for line in lines { Self.report("gleiche-vorlage \(line)") }
        XCTAssertEqual(lines.count, 24, Self.pinMessage)
    }

    func testReportTemplateContentLevelAndTop1Counts() {
        let top1 = Self.top1Templates()
        for id in top1.keys.sorted() {
            guard let template = ProgramTemplates.all.first(where: { $0.id == id }) else { continue }
            let shares = Self.contentShares(template.days)
            let tags = template.targetExperience.map(\.rawValue).sorted().joined(separator: "/")
            let counts = top1[id] ?? [:]
            Self.report(
                "vorlage \(id) tags=\(tags) inhalt=B\(Self.percent(shares.beginner))/I\(Self.percent(shares.intermediate))"
                    + "/A\(Self.percent(shares.advanced))/?\(Self.percent(shares.unknown))"
                    + " top1=starter:\(counts[.starter] ?? 0),returner:\(counts[.returner] ?? 0),erfahren:\(counts[.experienced] ?? 0)"
            )
        }
        for cell in Self.cells() {
            if let starterTop = Self.template(for: Self.path(cell, .starter, .current)) {
                let shares = Self.contentShares(starterTop.days)
                let above = shares.intermediate + shares.advanced
                if above >= Self.aboveBeginnerThreshold {
                    Self.report("starter-ueberinhalt \(cell.key) \(starterTop.id) \(Self.percent(above))")
                }
            }
            if let experiencedTop = Self.template(for: Self.path(cell, .experienced, .current)) {
                let shares = Self.contentShares(experiencedTop.days)
                if shares.beginner >= Self.beginnerContentThreshold {
                    Self.report("erfahren-einsteigerinhalt \(cell.key) \(experiencedTop.id) \(Self.percent(shares.beginner))")
                }
            }
        }
    }

    /// Geraeteart einer Uebung fuer den Vergleich erzeugter Plaene.
    static func equipmentClass(_ name: String) -> String {
        switch ExerciseLibraryData.byName[name]?.equipment {
        case .machine?, .cable?: return "maschineKabel"
        case .dumbbell?: return "kurzhantel"
        case .barbell?: return "langhantel"
        case .bodyweight?: return "koerpergewicht"
        default: return "uebrige"
        }
    }

    /// Berichtsfelder fuer eine Menge Uebungen: Anteil je Geraeteart, Saetze je Uebung und Wiederholungs-Minimum je
    /// Uebung. Haltezeiten (`isTimeBased`) stehen in Sekunden in `repsMin` und zaehlen nicht ins Wiederholungs-Minimum;
    /// ohne eine einzige Wiederholungs-Uebung steht `wdhMin=-`. `nil` ohne Uebungen.
    static func mixFields(_ exercises: [ExerciseSpec]) -> String? {
        guard !exercises.isEmpty else { return nil }
        let total = Double(exercises.count)
        var byClass: [String: Int] = [:]
        for exercise in exercises { byClass[equipmentClass(exercise.name), default: 0] += 1 }
        func share(_ key: String) -> String { percent(Double(byClass[key] ?? 0) / total) }
        let sets = Double(exercises.reduce(0) { $0 + $1.sets }) / total
        let repBased = exercises.filter { !$0.isTimeBased }
        let repsMin = repBased.isEmpty ? "-" : String(format: "%.1f", Double(repBased.reduce(0) { $0 + $1.repsMin }) / Double(repBased.count))
        return "maschineKabel=\(share("maschineKabel")) kurzhantel=\(share("kurzhantel")) langhantel=\(share("langhantel"))"
            + " koerpergewicht=\(share("koerpergewicht")) uebrige=\(share("uebrige"))"
            + " saetzeProUebung=\(String(format: "%.2f", sets)) wdhMin=\(repsMin)"
    }

    /// Arbeitsuebungen der harten Krafttage (`Matrix.strengthExercises`, wie in den uebrigen Matrix-Berichten): ohne
    /// "Aktive Erholung", Ausdauer-Eintraege und Warm-up - ihre Saetze und Wiederholungen sind nicht vergleichbar, und
    /// Einsteiger haben mehr Erholungstage als Erfahrene.
    func testReportGeneratedPlansByExperience() {
        for environment in EnvironmentType.allCases {
            for track in ExperienceTrack.allCases {
                var cellCount = 0
                var exercises: [ExerciseSpec] = []
                for cell in Self.cells() where cell.shape.environment == environment {
                    let outcome = Matrix.recommended(Self.scenario(cell, track))
                    guard outcome.kind == .generated else { continue }
                    cellCount += 1
                    exercises += Matrix.strengthExercises(outcome.days)
                }
                let prefix = "erzeugt \(environment.rawValue) \(track.rawValue) zellen=\(cellCount)"
                Self.report(Self.mixFields(exercises).map { "\(prefix) \($0)" } ?? "\(prefix) uebungen=0")
            }
        }
    }

    /// Arbeitsuebungen der harten Krafttage des Plans, den `generate` fuer diese Zelle baut (unabhaengig davon, ob die
    /// App dort eine Vorlage empfiehlt); leer, wenn `generate` keinen Plan liefert.
    static func generatedExercises(_ cell: Cell, _ track: ExperienceTrack) -> [ExerciseSpec] {
        guard case let .generated(generated) = OnboardingPlanRecommender.generate(request(cell, track)) else { return [] }
        return Matrix.strengthExercises(generated.result.days.map(\.spec))
    }

    /// Pfad-Bilanz eines Ortes fuer einen Track: wie viele Zellen heute eine Vorlage, einen erzeugten Plan oder einen
    /// sichtbaren Konflikt (kein Plan) ergeben. Die Konflikt-Zellen stehen einzeln mit ihrem Pfad in der Liste.
    static func pathBalance(
        _ environment: EnvironmentType, _ track: ExperienceTrack
    ) -> (cells: Int, templates: Int, generated: Int, conflicts: [String]) {
        var balance = (cells: 0, templates: 0, generated: 0, conflicts: [String]())
        for cell in cells() where cell.shape.environment == environment {
            let resolved = path(cell, track, .current)
            balance.cells += 1
            if resolved.hasPrefix("template:") {
                balance.templates += 1
            } else if resolved == "generated" {
                balance.generated += 1
            } else {
                balance.conflicts.append("\(cell.key) \(resolved)")
            }
        }
        return balance
    }

    /// Gleiche Zelle, nur der Track wechselt: baut `generate` fuer Einsteiger und Erfahrene verschiedene Plaene?
    /// `testReportGeneratedPlansByExperience` zaehlt je Track andere Zellen (nur die, in denen die App heute erzeugt);
    /// hier ist die Zellenmenge fuer beide Tracks dieselbe.
    func testReportGeneratedPlansPairedByCell() {
        for environment in EnvironmentType.allCases {
            var cellCount = 0
            var sameExercises = 0
            var starter: [ExerciseSpec] = []
            var experienced: [ExerciseSpec] = []
            for cell in Self.cells() where cell.shape.environment == environment {
                let forStarter = Self.generatedExercises(cell, .starter)
                let forExperienced = Self.generatedExercises(cell, .experienced)
                guard !forStarter.isEmpty, !forExperienced.isEmpty else { continue }
                cellCount += 1
                if forStarter.map(\.name) == forExperienced.map(\.name) { sameExercises += 1 }
                starter += forStarter
                experienced += forExperienced
            }
            Self.report("gepaart \(environment.rawValue) zellen=\(cellCount) gleicheUebungen=\(sameExercises)")
            if let starterMix = Self.mixFields(starter), let experiencedMix = Self.mixFields(experienced) {
                Self.report("gepaart \(environment.rawValue) einsteiger \(starterMix)")
                Self.report("gepaart \(environment.rawValue) erfahren \(experiencedMix)")
            }
            // Ein greifbares Beispiel: Muskelaufbau mit 3 Tagen, erster Tag beider Plaene.
            if let sample = Self.cells().first(where: { $0.shape.environment == environment && $0.days == 3 && $0.goal == .hypertrophy }) {
                for track in [ExperienceTrack.starter, .experienced] {
                    Self.report("gepaart-beispiel \(environment.rawValue) \(sample.key) \(track.rawValue) tag1=\(Self.generatedVerdict(sample, track).firstDay)")
                }
            }
        }
    }

    func testMixFieldsAveragesPerExerciseAndHandlesEmptyInput() throws {
        XCTAssertNil(Self.mixFields([]))
        let machine = try XCTUnwrap(ExerciseLibraryData.all.first { $0.equipment == .machine }?.name)
        let barbell = try XCTUnwrap(ExerciseLibraryData.all.first { $0.equipment == .barbell }?.name)
        let fields = try XCTUnwrap(Self.mixFields([
            ExerciseSpec(name: machine, sets: 2, repsMin: 10, repsMax: 12),
            ExerciseSpec(name: barbell, sets: 4, repsMin: 6, repsMax: 8)
        ]))
        XCTAssertEqual(
            fields,
            "maschineKabel=50% kurzhantel=0% langhantel=50% koerpergewicht=0% uebrige=0% saetzeProUebung=3.00 wdhMin=8.0"
        )
    }

    func testMixFieldsLeavesTimedHoldsOutOfTheRepetitionAverage() throws {
        let hold = try XCTUnwrap(ExerciseLibraryData.all.first { $0.isTimeBased && $0.equipment == .bodyweight }?.name)
        let barbell = try XCTUnwrap(ExerciseLibraryData.all.first { $0.equipment == .barbell && !$0.isTimeBased }?.name)
        // Haltezeiten stehen in Sekunden in `repsMin` (PlanGenerator.prescription): 30 "Wdh." waeren 30 Sekunden Halten.
        let mixed = try XCTUnwrap(Self.mixFields([
            ExerciseSpec(name: hold, sets: 3, repsMin: 30, repsMax: 45),
            ExerciseSpec(name: barbell, sets: 3, repsMin: 8, repsMax: 10)
        ]))
        XCTAssertTrue(mixed.hasSuffix("saetzeProUebung=3.00 wdhMin=8.0"), mixed)
        // Nur Haltezeiten: kein Wiederholungs-Mittel (kein NaN, keine Sekunden als Wiederholungen).
        let onlyHold = try XCTUnwrap(Self.mixFields([ExerciseSpec(name: hold, sets: 3, repsMin: 30, repsMax: 45)]))
        XCTAssertTrue(onlyHold.hasSuffix("wdhMin=-"), onlyHold)
    }

    func testGeneratedExercisesLeaveOutTheActiveRecoveryDays() throws {
        // 7 Tage als Einsteiger: wenige harte Tage, der Rest "Aktive Erholung" (WeeklyLoadPolicy).
        let cell = try XCTUnwrap(Self.cells().first { $0.shape.environment == .gym && $0.goal == .hypertrophy && $0.days == 7 })
        guard case let .generated(generated) = OnboardingPlanRecommender.generate(Self.request(cell, .starter)) else {
            return XCTFail("generate liefert fuer \(cell.key) keinen Plan")
        }
        let days = generated.result.days.map(\.spec)
        XCTAssertGreaterThan(days.filter(ActiveRecoveryDay.isRecoveryDay).count, 0, "Voraussetzung: der Plan hat Erholungstage")
        let returned = Self.generatedExercises(cell, .starter)
        XCTAssertEqual(returned, Matrix.strengthExercises(days))
        XCTAssertLessThan(returned.count, days.flatMap(\.exercises).filter { !$0.isCardio }.count, "die Erholungstage muessen herausfallen")
    }

    func testReportPathBalanceNamesEveryCellWithoutAPlan() {
        for environment in EnvironmentType.allCases {
            for track in ExperienceTrack.allCases {
                let balance = Self.pathBalance(environment, track)
                let kinds = Self.cells().filter { $0.shape.environment == environment }
                    .map { Matrix.recommended(Self.scenario($0, track)).kind }
                let label = "\(environment.rawValue)/\(track.rawValue)"
                XCTAssertEqual(balance.cells, kinds.count, label)
                XCTAssertEqual(balance.templates, kinds.filter { $0 == .template }.count, label)
                XCTAssertEqual(balance.generated, kinds.filter { $0 == .generated }.count, label)
                XCTAssertEqual(balance.conflicts.count, kinds.filter { $0 == .conflict }.count, label)
                XCTAssertEqual(balance.templates + balance.generated + balance.conflicts.count, balance.cells, "\(label): jede Zelle zaehlt genau einmal")
                Self.report(
                    "pfade \(environment.rawValue) \(track.rawValue) zellen=\(balance.cells) vorlage=\(balance.templates)"
                        + " erzeugt=\(balance.generated) konflikt=\(balance.conflicts.count)"
                )
                for conflict in balance.conflicts { Self.report("pfad-konflikt \(environment.rawValue) \(track.rawValue) \(conflict)") }
            }
        }
    }

    // MARK: - Was-waere-wenn-Varianten

    func testReportWhatIfVariants() {
        for variant in Variant.allCases where variant != .current {
            var lines: [String] = []
            for cell in Self.cells() {
                for track in ExperienceTrack.allCases {
                    let before = Self.path(cell, track, .current)
                    let after = Self.path(cell, track, variant)
                    guard before != after else { continue }
                    // `vorher` = Urteil des Plans, den die App heute liefert; `urteil` = Urteil des erzeugten Ersatzes.
                    let today = Matrix.recommended(Self.scenario(cell, track)).verdict.rawValue.lowercased()
                    var line = "\(cell.key) \(track.rawValue) \(before) -> \(after) vorher=\(today)"
                    if after == "generated" {
                        let generated = Self.generatedVerdict(cell, track)
                        let limits = generated.limits.isEmpty ? "-" : generated.limits.joined(separator: ",")
                        line += " urteil=\(generated.verdict.rawValue.lowercased()) grenzen=\(limits) tag1=\(generated.firstDay)"
                    }
                    lines.append(line)
                }
            }
            Self.report("wennDann \(variant.rawValue) aenderungen=\(lines.count)")
            for line in lines { Self.report("wennDann \(variant.rawValue) \(line)") }
            XCTAssertEqual(lines.count, Self.pinnedWhatIfChanges[variant], "\(variant.rawValue): \(Self.pinMessage)")
        }
    }

    /// Geaenderte Laeufe je Variante (Zelle x Track), Stand Messbericht 2026-12-11.
    static let pinnedWhatIfChanges: [Variant: Int] = [.v1: 8, .v2: 8, .v3: 6]

    func testV1ChangesOnlyTheExperienceTagOfFullBody2x() {
        let list = Self.templates(for: .v1, request: Self.request(Self.cells()[0], .starter))
        XCTAssertEqual(list.count, ProgramTemplates.all.count)
        let changed = list.filter { !ProgramTemplates.all.contains($0) }
        XCTAssertEqual(changed.map(\.id), ["full_body_2x"])
        XCTAssertEqual(changed.first?.targetExperience, [.intermediate, .advanced])
    }

    func testV2OnlyChangesBeginnersAndReturners() {
        for cell in Self.cells() {
            XCTAssertEqual(Self.path(cell, .experienced, .v2), Self.path(cell, .experienced, .v1), cell.key)
            for track in [ExperienceTrack.starter, .returner] {
                let request = Self.request(cell, track)
                XCTAssertTrue(
                    Self.templates(for: .v2, request: request).allSatisfy { $0.targetEnvironment == request.environment },
                    "\(cell.key)/\(track.rawValue)"
                )
            }
        }
    }

    func testV3OnlyChangesExperiencedRuns() {
        for cell in Self.cells() {
            for track in [ExperienceTrack.starter, .returner] {
                XCTAssertEqual(Self.path(cell, track, .v3), Self.path(cell, track, .current), "\(cell.key)/\(track.rawValue)")
            }
        }
        let experienced = Self.templates(for: .v3, request: Self.request(Self.cells()[0], .experienced))
        XCTAssertTrue(experienced.allSatisfy { Self.contentShares($0.days).beginner < Self.beginnerContentThreshold })
    }

    // MARK: - Start-Check-Tausch

    func testSwappedCountComparesPerDayAsMultiset() {
        func day(_ names: [String]) -> DaySpec {
            DaySpec(name: "Tag", type: .fullBody, sequenceIndex: 1, exercises:
                names.map { ExerciseSpec(name: $0, sets: 3, repsMin: 8, repsMax: 12) })
        }
        XCTAssertEqual(Self.swappedCount(before: [day(["A", "A"])], after: [day(["A"])]), 1)
        XCTAssertEqual(Self.swappedCount(before: [day(["A", "B"])], after: [day(["A", "C"])]), 1)
        XCTAssertEqual(Self.swappedCount(before: [day(["A", "B"])], after: [day(["B", "A"])]), 0)
        XCTAssertEqual(Self.swappedCount(before: [day(["A"])], after: [day(["A"])]), 0)
        // Je Tag, nicht ueber den ganzen Plan: A wandert von Tag 1 auf Tag 2, das zaehlt als Tausch.
        XCTAssertEqual(Self.swappedCount(before: [day(["A"]), day(["B"])], after: [day(["B"]), day(["A"])]), 2)
    }

    func testSwapShareIsMonotoneInTheBands() throws {
        let byName = Dictionary(uniqueKeysWithValues: Matrix.bandVariants.map { ($0.name, $0.bands) })
        let high = try XCTUnwrap(byName["high"])
        let conservative = try XCTUnwrap(byName["conservative"])
        let veryLow = try XCTUnwrap(byName["veryLow"])
        for template in ProgramTemplates.all where !template.isSportSpecific {
            let shares = [high, conservative, veryLow].map { Self.swapShare(template, bands: $0) }
            XCTAssertGreaterThanOrEqual(shares[0], 0, template.id)
            XCTAssertLessThanOrEqual(shares[0], shares[1], template.id)
            XCTAssertLessThanOrEqual(shares[1], shares[2], template.id)
            XCTAssertLessThanOrEqual(shares[2], 1, template.id)
        }
    }

    func testReportBaselineSwapsAndPhase4Trigger() {
        var triggered = Set<String>()
        for id in Self.top1Templates().keys.sorted() {
            guard let template = ProgramTemplates.all.first(where: { $0.id == id }) else { continue }
            var parts: [String] = []
            for variant in Matrix.bandVariants {
                let share = Self.swapShare(template, bands: variant.bands)
                parts.append("\(variant.name)=\(Self.percent(share))")
                if variant.name == "veryLow" || variant.name == "mixed", share > Self.phase4Threshold {
                    triggered.insert(id)
                }
            }
            Self.report("tausch \(id) \(parts.joined(separator: " "))")
        }
        Self.report("ausloeser-phase4=\(triggered.isEmpty ? "nein" : "ja") vorlagen=\(triggered.sorted().joined(separator: ","))")
        XCTAssertFalse(triggered.isEmpty, Self.pinMessage)
        XCTAssertEqual(triggered.sorted(), Self.pinnedPhase4Templates, Self.pinMessage)
    }

    /// Top-1-Vorlagen mit mehr als einem Drittel getauschter Uebungen bei `veryLow` oder `mixed`, Stand Messbericht 2026-12-11.
    static let pinnedPhase4Templates = [
        "bro_split", "crossfit_weighted", "fat_loss_fullbody", "full_body", "full_body_1x", "full_body_2x",
        "full_body_3x_experienced", "home_gym_1x", "home_gym_2x", "home_gym_hero", "hybrid_balanced", "hybrid_beginner",
        "hybrid_performance", "kettlebell_complexes", "powerlifting_5x5", "push_pull_legs", "push_pull_legs_7x", "upper_lower"
    ]

    func testGeneratedVerdictNamesTheFirstDayOfAGeneratedPlan() throws {
        let generatedCell = try XCTUnwrap(Self.cells().first { Self.path($0, .starter, .current) == "generated" })
        let generated = Self.generatedVerdict(generatedCell, .starter)
        XCTAssertFalse(generated.firstDay.isEmpty, generatedCell.key)
        XCTAssertNotEqual(generated.verdict, .fail, generatedCell.key)

        // Auch in einer Zelle, in der die App eine Vorlage empfiehlt, liefert der Helfer den Plan, den `generate` baut:
        // die Was-waere-wenn-Zeilen brauchen ihn, sobald eine Variante von der Vorlage auf "generated" wechselt.
        let templateCell = try XCTUnwrap(Self.cells().first { Self.template(for: Self.path($0, .starter, .current)) != nil })
        XCTAssertNotEqual(Self.generatedVerdict(templateCell, .starter).firstDay, "kein erzeugter Plan", templateCell.key)
    }
}

private extension ProgramTemplate {
    /// Kopie mit anderem Erfahrungs-Tag; alle uebrigen Felder (auch `slots`) bleiben unveraendert.
    func withTargetExperience(_ levels: [ExperienceLevel]) -> ProgramTemplate {
        ProgramTemplate(
            id: id, name: name, localizationKey: localizationKey, tagline: tagline, taglineKey: taglineKey,
            descriptionText: descriptionText, descriptionKey: descriptionKey, focus: focus, focusKey: focusKey,
            daysPerWeek: daysPerWeek, days: days, targetEnvironment: targetEnvironment, iconSystemName: iconSystemName,
            targetExperience: levels, targetGoals: targetGoals, equipmentVariants: equipmentVariants, slots: slots,
            isSportSpecific: isSportSpecific
        )
    }
}
