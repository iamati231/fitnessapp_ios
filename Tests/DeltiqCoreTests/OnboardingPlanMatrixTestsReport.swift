import XCTest
import Foundation
@testable import DeltiqCore

/// Messbericht, KEIN Pruefstein: druckt die Onboarding-Matrix (Ziel x Stufe x Ort x Tage) mit der Empfehlung, ALLEN
/// angebotenen Alternativen und dem Ergebnis von "Plan bauen" als JSON-Zeilen (`MXJ|{...}`) in den CI-Log. Es sind
/// dieselben Funktionen wie in der App (`OnboardingPlanRecommender`, `PlanGenerator`, `ExerciseAlternativeFinder`),
/// keine eigene Logik. Der Klassenname enthaelt `OnboardingPlanMatrixTests`, damit der Filter im CI-Schritt
/// "Plan-Qualitaetsbericht" ihn mitnimmt (nur dort ist die Konsolenausgabe bestandener Tests sichtbar).
final class OnboardingPlanMatrixTestsReport: XCTestCase {
    private typealias Matrix = OnboardingPlanMatrixTests

    private static func json(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func emit(_ object: [String: Any]) {
        print("MXJ|" + json(object))
    }

    private static func equipmentName(of exerciseName: String) -> String {
        ExerciseLibraryData.byName[exerciseName].map { String(describing: $0.equipment) } ?? "?"
    }

    /// Ein Tag als JSON: Name, Uebungen mit Saetzen/Wiederholungen, Geraeteklasse je Uebung, geschaetzte Dauer.
    private static func dayJSON(_ day: DaySpec) -> [String: Any] {
        let items = day.exercises.map { exercise -> String in
            let role = exercise.role == .workingSet ? "" : " {\(exercise.role.rawValue)}"
            if exercise.isCardio {
                let target = exercise.targetDurationMinutes.map { "\($0) min" }
                    ?? exercise.targetDistanceKm.map { "\($0) km" } ?? "-"
                return "\(exercise.name) [\(target)]\(role)"
            }
            let unit = exercise.isTimeBased ? " s" : ""
            return "\(exercise.name) \(exercise.sets)x\(exercise.repsMin)-\(exercise.repsMax)\(unit)\(role)"
        }
        var object: [String: Any] = [
            "n": day.name, "ex": items, "eq": day.exercises.map { equipmentName(of: $0.name) }
        ]
        if let seconds = PlanTimeEstimate.seconds(of: day) { object["min"] = Int((Double(seconds) / 60).rounded()) }
        if let format = day.timeFormat { object["fmt"] = format.rawValue }
        return object
    }

    func testPrintMatrixWithAllAlternativesAndBuilderPlans() {
        // Jeder Plan wird einmal gedruckt (Signatur = Inhalt der harten Tage); die Kombinationen verweisen per Kennung darauf.
        var planIDs: [String: String] = [:]
        var strengthNames: Set<String> = []
        func register(_ days: [DaySpec]) -> String {
            let hardDays = days.filter { !ActiveRecoveryDay.isRecoveryDay($0) }
            let dayObjects = hardDays.map(Self.dayJSON)
            let signature = Self.json(["d": dayObjects])
            if let known = planIDs[signature] { return known }
            let id = "P\(planIDs.count + 1)"
            planIDs[signature] = id
            for day in hardDays { for exercise in day.exercises where !exercise.isCardio { strengthNames.insert(exercise.name) } }
            Self.emit(["t": "plan", "id": id, "days": dayObjects])
            return id
        }

        // Katalog: jede kuratierte Vorlage, wie im Katalog geschrieben (vor Geraete-Aufloesung).
        for template in ProgramTemplates.all {
            Self.emit([
                "t": "tpl", "id": template.id, "name": template.name, "days": template.daysPerWeek,
                "goals": template.targetGoals.map(\.rawValue), "exp": template.targetExperience.map(\.rawValue),
                "env": template.targetEnvironment.rawValue, "sport": template.isSportSpecific,
                "plan": template.days.map(Self.dayJSON)
            ])
        }

        // Onboarding-Matrix: 6 Ziele x 3 Stufen (Einsteiger, Wiedereinsteiger, Erfahren) x 3 Orte x 1-7 freie Tage.
        let shapes: [Matrix.Shape] = [Matrix.gymAssumption, Matrix.homeGym, Matrix.noEquipment]
        let tracks: [ExperienceTrack] = [.starter, .returner, .experienced]
        var combos = 0
        for shape in shapes {
            for goal in TrainingGoal.allCases {
                for track in tracks {
                    for days in 1...7 {
                        let scenario = Matrix.scenario(goal, track.asExperienceLevel, days: days, shape: shape, track: track)
                        let context = Matrix.context(scenario)
                        let request = Matrix.request(scenario, context)
                        let ranked = OnboardingPlanRecommender.rankedTemplates(for: request).templates
                        let recommended = Matrix.recommended(scenario)
                        let builder = Matrix.builderOutcome(scenario)
                        var row: [String: Any] = [
                            "t": "combo", "env": shape.environment.rawValue, "envName": shape.name, "goal": goal.rawValue,
                            "track": track.rawValue, "avail": days, "hard": request.trainingDays,
                            "max": WeeklyLoadPolicy.maxTrainingDays(track: track),
                            "path": recommended.path, "verdict": recommended.verdict.rawValue,
                            "limits": recommended.limitations.map(\.code), "ranked": ranked.map(\.id),
                            "bverdict": builder.verdict.rawValue, "blimits": builder.limitations.map(\.code),
                            "brec": builder.recoveryDayCount
                        ]
                        if !recommended.days.isEmpty { row["top"] = register(recommended.days); row["trec"] = recommended.recoveryDayCount }
                        if !builder.days.isEmpty { row["builder"] = register(builder.days) }
                        Self.emit(row)
                        combos += 1
                    }
                }
            }
        }

        // Uebungs-Alternativen ("Alternative"-Knopf je Uebung in Plan bauen): Gym-Standardannahme, Einsteiger/Erfahren,
        // ohne Tageskontext (in der App faellt zusaetzlich weg, was der Tag schon traegt).
        let probe = Matrix.scenario(.hypertrophy, .beginner, days: 3, shape: Matrix.gymAssumption, track: .starter)
        let gymContext = Matrix.context(probe)
        let levels: [(String, ExperienceLevel)] = [("beginner", .beginner), ("intermediate", .intermediate)]
        for name in strengthNames.sorted() {
            var row: [String: Any] = ["t": "alt", "ex": name, "eq": Self.equipmentName(of: name)]
            for (key, level) in levels {
                let alternatives = ExerciseAlternativeFinder.alternatives(
                    for: name, equipmentPool: gymContext.builderEquipmentPreferences,
                    maxExperience: level.asDifficultyLevel, profile: gymContext.effectiveProfile,
                    baselineBands: BaselineBands.conservative, alongside: [], limit: 8
                )
                row[key] = alternatives.map { "\($0.name) (\(Self.equipmentName(of: $0.name)))" }
            }
            Self.emit(row)
        }

        print("=== MXJ fertig: \(combos) Kombinationen, \(planIDs.count) Plaene, \(strengthNames.count) Uebungen, "
              + "\(ProgramTemplates.all.count) Vorlagen")
        XCTAssertEqual(combos, 378, "6 Ziele x 3 Stufen x 3 Orte x 7 Tage")
    }
}
