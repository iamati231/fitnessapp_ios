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
}
