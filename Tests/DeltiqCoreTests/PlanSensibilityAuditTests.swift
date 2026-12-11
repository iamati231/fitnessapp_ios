import XCTest
@testable import DeltiqCore

/// Audit der Planerstellung: druckt je Kombination aus Ziel x Ausstattung x Erfahrung x Tage x Pfad (Empfehlung bzw.
/// Plan-Builder) den vollstaendigen Plan als `P2PLAN|...`-Zeile. Die Bewertung (Geraeteklasse, Behelfsuebungen,
/// Ausgewogenheit, Niveau) passiert ausserhalb gegen den Katalog; dieser Test urteilt nicht.
final class PlanSensibilityAuditTests: XCTestCase {

    private typealias Matrix = OnboardingPlanMatrixTests

    private static let shapes: [Matrix.Shape] = [
        Matrix.gymAssumption, Matrix.gymWithExclusions, Matrix.machinesOnly,
        Matrix.homeGym, Matrix.dumbbellsOnly, Matrix.bandsOnly, Matrix.noEquipment
    ]

    private static let personas: [(name: String, level: ExperienceLevel, track: ExperienceTrack)] = [
        ("starter", .beginner, .starter), ("returner", .beginner, .returner),
        ("experienced", .intermediate, .experienced), ("advanced", .advanced, .experienced)
    ]

    func testPrintPlanSensibilityAudit() {
        var printed = 0
        for goal in TrainingGoal.allCases {
            for shape in Self.shapes {
                for persona in Self.personas {
                    for days in 1...7 {
                        let scenario = Matrix.scenario(goal, persona.level, days: days, shape: shape, track: persona.track)
                        for outcome in [Matrix.recommended(scenario), Matrix.builderOutcome(scenario)] {
                            print(Self.line(outcome, persona: persona.name))
                            fflush(stdout)
                            printed += 1
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(printed, 0)
    }

    private static func line(_ outcome: Matrix.Outcome, persona: String) -> String {
        let scenario = outcome.scenario
        let days = outcome.days.map { day -> String in
            let exercises = day.exercises.map { "\($0.name)~\($0.sets)~\($0.repsMin)-\($0.repsMax)~\($0.targetRir)" }
            return "\(day.name)[\(day.type.rawValue)]{" + exercises.joined(separator: ";;") + "}"
        }
        return ["P2PLAN", outcome.kind.rawValue, outcome.path, scenario.goal.rawValue, scenario.shape.name, persona,
                String(scenario.days), "\(outcome.verdict)", outcome.reason, days.joined(separator: "@@")]
            .joined(separator: "|")
    }
}
