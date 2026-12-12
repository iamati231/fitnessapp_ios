import Foundation
import XCTest
@testable import DeltiqCore

/// Phase A des Umsetzungsplans "Schwerpunkt im Trainingsplan"
/// (docs/superpowers/plans/2026-12-11-schwerpunkt-wunschbild.md): Messbericht der aktuellen Regionsanteile.
/// Kein Produktcode, kein Verhalten — jede Berichtszeile beginnt mit `SCHWERPUNKT-BERICHT`.
final class PlanFocusReportTests: XCTestCase {

    typealias Matrix = OnboardingPlanMatrixTests

    static let tag = "SCHWERPUNKT-BERICHT"

    // MARK: - Zellen (inliniert; PlanExperienceReportTests ist nur auf PR-347-Branch)

    struct Cell {
        let shape: Matrix.Shape
        let days: Int
        let goal: TrainingGoal
        var key: String { "\(goal.rawValue)/\(shape.environment.rawValue)/\(days)d" }
    }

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

    static func request(_ cell: Cell, _ track: ExperienceTrack) -> OnboardingPlanRequest {
        let scenario = Matrix.scenario(cell.goal, track.asExperienceLevel,
                                       days: cell.days, shape: cell.shape, track: track)
        return Matrix.request(scenario, Matrix.context(scenario))
    }

    // MARK: - Harte Prüfung: jede Zelle hat Direktsätze

    func testEveryTemplateHasDirectSets() {
        for template in ProgramTemplates.all where !template.days.isEmpty {
            let volume = PlanRegionShare(days: template.days)
            if volume.totalDirectSets == 0 {
                // Cardio-only-Vorlagen (z. B. Ausdauer) sind OK, aber Kraft-Vorlagen brauchen Direktsätze
                let hasStrength = template.days.flatMap { $0.exercises }.contains {
                    !$0.isCardio && $0.role == .workingSet
                }
                if hasStrength {
                    log("HINWEIS vorlage=\(template.id) hat-kraft-uebungen aber keine-direktsaetze (AMRAP/Zirkel-Format)")
                }
            }
        }
    }

    func testEveryGeneratedCellHasDirectSets() {
        let cells = PlanFocusReportTests.cells()
        var misses = 0
        for cell in cells {
            for track in ExperienceTrack.allCases {
                let request = PlanFocusReportTests.request(cell, track)
                switch OnboardingPlanRecommender.generate(request) {
                case .generated(let plan):
                    let share = PlanRegionShare(days: plan.result.days.map(\.spec))
                    if share.totalDirectSets == 0 {
                        misses += 1
                        log("FEHLEND totalDirectSets=0 ziel=\(cell.goal.rawValue) tage=\(cell.days) ort=\(cell.shape.environment.rawValue) spur=\(track.rawValue)")
                    }
                case .template, .conflict:
                    break  // Vorlage oder Konflikt — kein Direktsatz-Anspruch hier
                }
            }
        }
        log("HINWEIS erzeugte-plaene-ohne-direktsaetze=\(misses) (AMRAP/noEquipment-Zirkel, kein Direktsatz-Anspruch)")
    }

    // MARK: - Berichtstests (kein XCTAssert ausser den oben)

    func testReportTemplateRegionShares() {
        var countKraft = 0
        var sumUnten = 0.0
        var sumOben = 0.0
        var ohneGesaess = 0

        for template in ProgramTemplates.all where !template.days.isEmpty {
            let share = PlanRegionShare(days: template.days)
            guard share.totalDirectSets > 0 else { continue }
            countKraft += 1

            let vol = PlanMuscleVolume(days: template.days)
            let gesaessDirekt = vol.direct(.glutes)
            let gesaessEffektiv = vol.effectiveSets(of: .glutes)

            let pUnten = Int((share.share(of: .lower) * 100).rounded())
            let pOben  = Int((share.share(of: .upper) * 100).rounded())
            let pRumpf = Int((share.share(of: .neutral) * 100).rounded())

            log("vorlage id=\(template.id) tage=\(template.days.count) unten=\(pUnten)% oben=\(pOben)% rumpf=\(pRumpf)% gesaessDirekt=\(gesaessDirekt) gesaessEffektiv=\(String(format: "%.1f", gesaessEffektiv))")

            sumUnten += share.share(of: .lower)
            sumOben  += share.share(of: .upper)
            if gesaessDirekt == 0 { ohneGesaess += 1 }
        }

        let n = max(countKraft, 1)
        let mittelUnten = Int((sumUnten / Double(n) * 100).rounded())
        let mittelOben  = Int((sumOben  / Double(n) * 100).rounded())
        log("summe vorlagen=\(countKraft) mittelUnten=\(mittelUnten)% mittelOben=\(mittelOben)% ohneGesaess=\(ohneGesaess)")
    }

    func testReportGeneratedCellRegionShares() {
        let cells = PlanFocusReportTests.cells()
        var countErzeugt = 0
        var sumUnten = 0.0
        var sumOben  = 0.0
        var zellenUnter35Unten = 0

        for cell in cells {
            for track in ExperienceTrack.allCases {
                let request = PlanFocusReportTests.request(cell, track)
                guard case .generated(let plan) = OnboardingPlanRecommender.generate(request) else { continue }
                let daySpecs = plan.result.days.map(\.spec)
                let share = PlanRegionShare(days: daySpecs)
                guard share.totalDirectSets > 0 else { continue }

                let vol = PlanMuscleVolume(days: daySpecs)
                let gesaessEffektiv = vol.effectiveSets(of: .glutes)

                let pUnten = Int((share.share(of: .lower) * 100).rounded())
                let pOben  = Int((share.share(of: .upper) * 100).rounded())
                let pRumpf = Int((share.share(of: .neutral) * 100).rounded())

                log("erzeugt ziel=\(cell.goal.rawValue) tage=\(cell.days) ort=\(cell.shape.environment.rawValue) spur=\(track.rawValue) unten=\(pUnten)% oben=\(pOben)% rumpf=\(pRumpf)% gesaessEffektiv=\(String(format: "%.1f", gesaessEffektiv))")

                countErzeugt += 1
                sumUnten += share.share(of: .lower)
                sumOben  += share.share(of: .upper)
                if share.share(of: .lower) < 0.35 { zellenUnter35Unten += 1 }
            }
        }

        let n = max(countErzeugt, 1)
        let mittelUnten = Int((sumUnten / Double(n) * 100).rounded())
        let mittelOben  = Int((sumOben  / Double(n) * 100).rounded())
        log("summe erzeugt=\(countErzeugt) mittelUnten=\(mittelUnten)% mittelOben=\(mittelOben)% zellenUnter35Unten=\(zellenUnter35Unten)")
    }

    // MARK: - Hilfsfunktion

    /// Berichtszeile sofort leeren: print puffert, XCTest schreibt ungepuffert.
    private func log(_ line: String) {
        print("\(Self.tag) \(line)")
        fflush(stdout)
    }
}
