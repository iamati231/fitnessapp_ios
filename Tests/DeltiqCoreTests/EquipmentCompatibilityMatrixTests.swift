import XCTest
@testable import DeltiqCore

/// Smart-Onboarding-Epic Phase 2 (Issue #308): "beginne bereits in Phase 2
/// mit einer automatisierten, erweiterbaren Testmatrix" (Review-Vorgabe
/// woertlich) — Umgebung x Equipment-Profil x Ziel x Tage fuer den Katalog-
/// Match-Pfad (`PlanMatchmaker`) UND (seit PR #309-Nachfolge, siehe unten)
/// denselben Equipment-Profil x Tage-Raum fuer den dynamischen Generator
/// (`PlanGenerator`) — beide Pfade werten jetzt dieselbe aufgeloeste
/// `UserEquipmentProfile` aus.
///
/// Neue Zeilen (weitere `profileShapes`/`environments`/`goals`/`dayCounts`)
/// werden einfach den statischen Arrays hinzugefuegt — kein neuer Test noetig.
/// Alle Pruefungen sind absichtlich STRUKTURELL (aus der Logik selbst
/// ableitbar), nicht auf geratene, konkrete Katalog-Ergebnisse pro Zelle
/// gestuetzt: Letzteres waere ohne lokal lauffaehige Tests (`swift test` ist
/// auf diesem Windows-Rechner durch einen OneDrive/Defender-Lock blockiert,
/// siehe Projekt-Memory) nicht verifizierbar und koennte falsche Erwartungen
/// einfrieren statt echte Regressionen zu fangen.
///
/// Unabhaengiges Review PR #309 ("Testmatrix deckt keine dynamische
/// Plangenerierung ab"): seit `PlanGenerator.strengthCandidates`
/// `equipmentProfile` auswertet (Issue #308 P1), deckt
/// `testMatrixGeneratorNeverSelectsEquipmentUnsatisfiedExercise` unten denselben
/// `profileShapes`/`dayCounts`-Raum auch fuer den dynamischen Generator ab —
/// die Cable/Band-Bibliotheksluecke (`TrainingTypeKind`-Datei-Kommentar in
/// `PlanGeneratorInput.swift`) bleibt davon unberuehrt, da `.cable`/`.band`
/// weiterhin keinen eigenen `TrainingTypeKind`-Fall haben.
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
        ProfileShape(name: "nur Kabelzug (Cable)", build: {
            var p = UserEquipmentProfile()
            p.availability[.cableStation] = .available
            p.confirmRemainingAsUnavailable()
            return p
        }),
        ProfileShape(name: "nur Widerstandsband", build: {
            var p = UserEquipmentProfile()
            p.availability[.resistanceBand] = .available
            p.confirmRemainingAsUnavailable()
            return p
        }),
        ProfileShape(name: "nur Maschine", build: {
            var p = UserEquipmentProfile()
            p.availability[.machineStation] = .available
            p.confirmRemainingAsUnavailable()
            return p
        }),
        ProfileShape(name: "eine Kurzhantel (kein Paar)", build: {
            var p = UserEquipmentProfile()
            p.availability[.dumbbell] = .available
            p.counts[.dumbbell] = 1
            p.confirmRemainingAsUnavailable()
            return p
        }),
        ProfileShape(name: "Langhantel ohne Rack", build: {
            var p = UserEquipmentProfile()
            p.availability[.barbell] = .available
            p.confirmRemainingAsUnavailable()
            return p
        }),
    ]

    private static let environments: [EnvironmentType] = [.gym, .homeGym, .noEquipment]
    private static let goals: [TrainingGoal] = [.strength, .hypertrophy, .hybrid, .weightLoss, .functional, .endurance]
    private static let dayCounts = [1, 2, 3, 4, 5, 6, 7]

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

    /// Dynamischer Generator-Pfad (siehe Datei-Kommentar oben): fuer jede
    /// `profileShapes`/`dayCounts`-Zelle darf KEINE generierte Uebung ein
    /// `equipmentRequirement` haben, das gegen dasselbe Profil nicht
    /// `.satisfied` ist. Staerker als der Katalog-Pfad oben (der `.unknown`
    /// noch mit "zu bestaetigen"-Hinweis zeigt) — der Generator waehlt ohne
    /// Rueckfrage final aus, `strengthCandidates` verlangt deshalb echtes
    /// `isSatisfied`, nicht nur "nicht definitiv unverfuegbar".
    func testMatrixGeneratorNeverSelectsEquipmentUnsatisfiedExercise() {
        let specsByName = Dictionary(uniqueKeysWithValues: ExerciseLibraryData.all.map { ($0.name, $0) })
        let kinds: [TrainingTypeKind] = [.barbell, .dumbbell, .kettlebell, .machine, .cable, .band, .bodyweight]
        for shape in Self.profileShapes {
            let profile = shape.build()
            for kind in kinds {
                for days in Self.dayCounts {
                    let selection = PlanGeneratorTypeSelection(
                        kind: kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: .intermediate
                    )
                    let generatorInput = PlanGeneratorInput(
                        selections: [selection], equipmentPreferences: [], usesFixedWeekdays: false,
                        equipmentProfile: profile
                    )
                    let result = PlanGenerator.generate(from: generatorInput)
                    for day in result.days {
                        for exercise in day.spec.exercises {
                            guard let spec = specsByName[exercise.name], let requirement = spec.equipmentRequirement else { continue }
                            let status = requirement.evaluate(against: profile)
                            XCTAssertTrue(status.isSatisfied,
                                "profil=\(shape.name) kind=\(kind) days=\(days): '\(exercise.name)' ist gegen " +
                                "dieses Profil nicht erfuellt (status=\(status)), darf vom Generator nicht gewaehlt werden")
                        }
                    }
                }
            }
        }
    }

    /// Unabhaengiges Review PR #309, Phase 2 Teil 2 (Issue #308): "niemals
    /// stillschweigend auf Koerpergewicht zurueckfallen fuer reine Kabel-/
    /// Band-Nutzer" UND "eine leere Ergebnisliste ist kein Abdeckungs-
    /// nachweis" — `testMatrixGeneratorNeverSelectsEquipmentUnsatisfiedExercise`
    /// oben haette bei einem leeren Ergebnis trivial (vakuos) bestanden.
    /// Prueft deshalb explizit NICHT-LEERE Ergebnisse mit neu abgedeckten
    /// Muskelgruppen fuer bestaetigt reine Kabel-/Band-Profile, ueber alle
    /// `dayCounts`.
    func testMatrixCableAndBandOnlyProfilesProduceNonEmptyPlansCoveringNewMuscleGroups() {
        var cableOnly = UserEquipmentProfile()
        cableOnly.availability[.cableStation] = .available
        cableOnly.confirmRemainingAsUnavailable()

        var bandOnly = UserEquipmentProfile()
        bandOnly.availability[.resistanceBand] = .available
        bandOnly.confirmRemainingAsUnavailable()

        let cases: [(name: String, kind: TrainingTypeKind, profile: UserEquipmentProfile, newMuscles: Set<MuscleGroup>)] = [
            ("Cable", .cable, cableOnly, [.quads, .hamstrings, .calves]),
            ("Band", .band, bandOnly, [.chest, .shoulders, .triceps, .hamstrings, .calves]),
        ]
        let muscleByName = Dictionary(uniqueKeysWithValues: ExerciseLibraryData.all.map { ($0.name, $0.primaryMuscle) })

        for testCase in cases {
            for days in Self.dayCounts {
                let selection = PlanGeneratorTypeSelection(
                    kind: testCase.kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: .intermediate
                )
                let generatorInput = PlanGeneratorInput(
                    selections: [selection], equipmentPreferences: [], usesFixedWeekdays: false,
                    equipmentProfile: testCase.profile
                )
                let result = PlanGenerator.generate(from: generatorInput)
                let usedNames = result.days.flatMap { $0.spec.exercises.map(\.name) }
                XCTAssertFalse(usedNames.isEmpty,
                    "\(testCase.name)-only, days=\(days): Generator darf fuer ein reines " +
                    "\(testCase.name)-Profil keinen leeren Plan liefern (stiller Bodyweight-Fallback waere " +
                    "sonst nicht von echter Abdeckung zu unterscheiden)")
                let usedMuscles = Set(usedNames.compactMap { muscleByName[$0] })
                XCTAssertFalse(usedMuscles.isDisjoint(with: testCase.newMuscles),
                    "\(testCase.name)-only, days=\(days): kein generierter Tag deckt eine der neu " +
                    "hinzugefuegten Muskelgruppen \(testCase.newMuscles) ab — Katalog-Erweiterung waere " +
                    "fuer den Generator unerreichbar")
            }
        }
    }
}
