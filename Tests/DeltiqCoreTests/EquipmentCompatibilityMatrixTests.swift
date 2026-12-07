import XCTest
@testable import DeltiqCore

/// Smart-Onboarding-Epic Phase 2 (Issue #308): "beginne bereits in Phase 2
/// mit einer automatisierten, erweiterbaren Testmatrix" (Review-Vorgabe
/// woertlich) — Umgebung x Equipment-Profil x Ziel x Tage fuer den Katalog-
/// Match-Pfad (`PlanMatchmaker`), wo die aufgeloeste `UserEquipmentProfile`-
/// Pruefung heute tatsaechlich greift. Der dynamische Generator nutzt sie
/// noch nicht (siehe `TrainingTypeKind`-Datei-Kommentar in
/// `PlanGeneratorInput.swift` — Cable/Band-Bibliotheksluecke) und ist
/// deshalb bewusst nicht Teil dieser Matrix.
///
/// Neue Zeilen (weitere `profileShapes`/`environments`/`goals`/`dayCounts`)
/// werden einfach den statischen Arrays hinzugefuegt — kein neuer Test noetig.
/// Beide Pruefungen sind absichtlich STRUKTURELL (aus der Logik selbst
/// ableitbar), nicht auf geratene, konkrete Katalog-Ergebnisse pro Zelle
/// gestuetzt: Letzteres waere ohne lokal lauffaehige Tests (`swift test` ist
/// auf diesem Windows-Rechner durch einen OneDrive/Defender-Lock blockiert,
/// siehe Projekt-Memory) nicht verifizierbar und koennte falsche Erwartungen
/// einfrieren statt echte Regressionen zu fangen.
final class EquipmentCompatibilityMatrixTests: XCTestCase {

    private struct ProfileShape {
        let name: String
        let build: () -> UserEquipmentProfile
    }

    private static let profileShapes: [ProfileShape] = [
        ProfileShape(name: "alles unbekannt (nie angefasst)", build: { UserEquipmentProfile() }),
        ProfileShape(name: "bestaetigt nur Koerpergewicht", build: {
            var p = UserEquipmentProfile(); p.confirmRemainingAsUnavailable(); return p
        }),
        ProfileShape(name: "volle Ausstattung", build: {
            var p = UserEquipmentProfile()
            for item in EquipmentItem.allCases { p.availability[item] = .available }
            p.counts[.dumbbell] = 2
            p.counts[.kettlebell] = 2
            return p
        }),
        ProfileShape(name: "nur Kurzhanteln (2x) + Verstellbank", build: {
            var p = UserEquipmentProfile()
            p.availability[.dumbbell] = .available
            p.counts[.dumbbell] = 2
            p.availability[.adjustableBench] = .available
            p.confirmRemainingAsUnavailable()
            return p
        }),
        ProfileShape(name: "nur Klimmzugstange", build: {
            var p = UserEquipmentProfile()
            p.availability[.pullUpBar] = .available
            p.confirmRemainingAsUnavailable()
            return p
        }),
    ]

    private static let environments: [EnvironmentType] = [.gym, .homeGym, .noEquipment]
    private static let goals: [TrainingGoal] = [.strength, .hypertrophy, .weightLoss, .functional]
    private static let dayCounts = [1, 2, 3, 4]

    /// Jedes zurueckgelieferte Template muss gegen DASSELBE Profil mindestens
    /// `.unknown` sein — `.unavailable` waere ein Bug in `equipmentMatches`
    /// selbst oder einem kuenftigen Aufrufer, der den Hard-Filter umgeht.
    /// Fallback (leere Liste) ist immer ein ehrlicher, gueltiger Ausgang
    /// (Review PR #307 Runde 5, Punkt 3) — kein Bug.
    func testMatrixNeverRecommendsDefinitelyUnavailableTemplate() {
        for environment in Self.environments {
            for shape in Self.profileShapes {
                let profile = shape.build()
                for goal in Self.goals {
                    for days in Self.dayCounts {
                        let answers = QuizAnswers(
                            goal: goal, experience: .intermediate, preferredDays: days, environment: environment,
                            equipmentProfile: profile
                        )
                        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: ProgramTemplates.all)
                        for template in result.templates {
                            let status = template.bestEquipmentCheckedVariant(against: profile).equipmentStatus
                            XCTAssertFalse(status.isUnavailable,
                                "env=\(environment) profil=\(shape.name) goal=\(goal) days=\(days): " +
                                "'\(template.id)' ist equipment-unavailable, darf aber nie empfohlen werden")
                        }
                    }
                }
            }
        }
    }

    /// Direkte, verallgemeinerte Regressionssicherung fuer den
    /// `bodyweightRecommendationAllowed`-Fix (Issue #308): bei bestaetigt
    /// VOLLER Ausstattung darf — unabhaengig von Ziel und Tagesanzahl — kein
    /// `.noEquipment`-Template erscheinen, weder fuer `.gym`- noch fuer
    /// `.homeGym`-Nutzer. Folgt direkt aus der Funktion selbst (irgendein
    /// verfuegbares `EquipmentItem` schliesst Bodyweight-Empfehlung aus),
    /// nicht aus einer Annahme ueber den Katalog-Inhalt.
    func testMatrixFullEquipmentNeverRecommendsNoEquipmentTemplateOnGymOrHomeGym() {
        var fullProfile = UserEquipmentProfile()
        for item in EquipmentItem.allCases { fullProfile.availability[item] = .available }
        fullProfile.counts[.dumbbell] = 2
        fullProfile.counts[.kettlebell] = 2

        for environment in [EnvironmentType.gym, .homeGym] {
            for goal in Self.goals {
                for days in Self.dayCounts {
                    let answers = QuizAnswers(
                        goal: goal, experience: .intermediate, preferredDays: days, environment: environment,
                        equipmentProfile: fullProfile
                    )
                    let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: ProgramTemplates.all)
                    XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment },
                        "env=\(environment) goal=\(goal) days=\(days): bei voller Ausstattung darf kein " +
                        "automatischer Bodyweight-Plan erscheinen")
                }
            }
        }
    }
}
