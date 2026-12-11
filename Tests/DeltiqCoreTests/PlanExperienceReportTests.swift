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
    enum Variant: String, CaseIterable {
        case current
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

    /// Bildet `OnboardingPlanRecommender.recommend` nach, mit der Vorlagenliste der Variante: erster Treffer des
    /// Matchmakers, sonst der erzeugte Plan, sonst der sichtbare Konflikt. Beschriftungen wie `Matrix.Outcome.path`.
    static func path(_ cell: Cell, _ track: ExperienceTrack, _ variant: Variant) -> String {
        let request = request(cell, track)
        let ranked = PlanMatchmaker.rankPlansDetailed(
            for: request.quizAnswers, templates: ProgramTemplates.all, experienceTrack: request.track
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

    /// Eine Berichtszeile im CI-Log.
    static func report(_ line: String) {
        print("\(tag) \(line)")
    }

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

    // MARK: - Bericht (druckt Zeilen, pinnt nichts; die Kernzahlen pinnt Aufgabe 5)

    func testReportSameTemplateForBeginnersAndExperienced() {
        var lines: [String] = []
        for cell in Self.cells() {
            let starter = Self.path(cell, .starter, .current)
            guard let top = Self.template(for: starter), starter == Self.path(cell, .experienced, .current) else { continue }
            lines.append("\(cell.key) \(top.id)")
        }
        Self.report("gleiche-vorlage anzahl=\(lines.count)")
        for line in lines { Self.report("gleiche-vorlage \(line)") }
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

    /// Nur Kraftuebungen (`!isCardio`): Saetze und Wiederholungen von Ausdauer-Eintraegen sind nicht vergleichbar.
    func testReportGeneratedPlansByExperience() {
        for environment in EnvironmentType.allCases {
            for track in ExperienceTrack.allCases {
                var cellCount = 0
                var exerciseCount = 0
                var totalSets = 0
                var totalRepsMin = 0
                var byClass: [String: Int] = [:]
                for cell in Self.cells() where cell.shape.environment == environment {
                    let outcome = Matrix.recommended(Self.scenario(cell, track))
                    guard outcome.kind == .generated else { continue }
                    cellCount += 1
                    for exercise in outcome.days.flatMap(\.exercises) where !exercise.isCardio {
                        exerciseCount += 1
                        totalSets += exercise.sets
                        totalRepsMin += exercise.repsMin
                        byClass[Self.equipmentClass(exercise.name), default: 0] += 1
                    }
                }
                let prefix = "erzeugt \(environment.rawValue) \(track.rawValue) zellen=\(cellCount)"
                guard exerciseCount > 0 else {
                    Self.report("\(prefix) uebungen=0")
                    continue
                }
                let total = Double(exerciseCount)
                func share(_ key: String) -> String { Self.percent(Double(byClass[key] ?? 0) / total) }
                Self.report(
                    "\(prefix) maschineKabel=\(share("maschineKabel")) kurzhantel=\(share("kurzhantel"))"
                        + " langhantel=\(share("langhantel")) koerpergewicht=\(share("koerpergewicht"))"
                        + " uebrige=\(share("uebrige"))"
                        + " saetzeProUebung=\(String(format: "%.2f", Double(totalSets) / total))"
                        + " wdhMin=\(String(format: "%.1f", Double(totalRepsMin) / total))"
                )
            }
        }
    }
}
