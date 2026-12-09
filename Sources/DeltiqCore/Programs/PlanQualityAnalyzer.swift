import Foundation

/// Phase 3 (Issue #310) / Phase 4 (#311): bewertet, WIE GUT ein generierter Plan
/// ist - nicht nur, ob die richtige Tagesanzahl herauskam. Reine Funktion ohne
/// Zustand, bewertet gegen denselben Uebungspool, den `PlanGenerator` nutzt
/// (`PlanGenerator.strengthPool`): Equipment, Baseline-Band, Deaktivierung,
/// `equipmentRequirement`, Dehnung und Konditionierung stecken so in EINER Pruefung.
///
/// Ergebnis-Semantik (fuer die Phase-4-Matrix):
/// - `issues` und `limitations` leer -> `.pass`
/// - nur `limitations` (Zeitbudget zu klein fuer volle Abdeckung, oder der Katalog
///   hat fuer Equipment/Stufe keine Uebung fuer eine Muskelgruppe/ein Muster)
///   -> `.conflict`: weder Generator noch Katalog koennen es besser, der Nutzer muss
///   es sehen
/// - sonst -> `.fail`: der Generator haette es besser machen koennen
public struct PlanQualityReport: Sendable {
    public struct Finding: Sendable, Hashable {
        public let code: String
        public let detail: String
    }

    public enum Verdict: String, Sendable {
        case pass = "PASS"
        case conflict = "CONFLICT"
        case fail = "FAIL"
    }

    public let issues: [Finding]
    public let limitations: [Finding]
    /// Summe der Uebungen aller Krafttage (ohne EMOM/Cardio).
    public let weeklyExerciseCount: Int
    public let coveredMajorMuscles: Set<MuscleGroup>
    public let coveredPatterns: Set<PlanMovementPattern>
    /// Geschaetzte Dauer je Krafttag in Minuten (`sets * (rest + 30s) + 20s` je Uebung).
    public let estimatedSessionMinutes: [Int]

    public var verdict: Verdict {
        issues.isEmpty ? (limitations.isEmpty ? .pass : .conflict) : .fail
    }

    /// Eine Zeile fuer Matrix-/CI-Logs: Urteil plus alle Codes.
    public var summary: String {
        let codes = issues.map { "FAIL:" + $0.code } + limitations.map { "LIMIT:" + $0.code }
        return ([verdict.rawValue] + codes).joined(separator: " ")
    }
}

public enum PlanQualityAnalyzer {
    private static let majorMuscles: [MuscleGroup] = [.chest, .back, .shoulders, .quads, .hamstrings, .glutes, .core]

    /// Wochen-Abdeckung (Muskeln/Muster) wird nur bei GENAU EINER Kraft-Selection
    /// bewertet - der Generator repariert pro Selection, bei mehreren Selections ist
    /// ein `DaySpec` ohne Herkunfts-ID keiner mehr eindeutig zuzuordnen (siehe
    /// `PlanGenerator.matchingSelection`). Alle Uebungs-/Tages-Pruefungen laufen immer.
    public static func analyze(_ result: PlanGenerator.Result, input: PlanGeneratorInput) -> PlanQualityReport {
        let selections = input.selections.filter { !$0.kind.isCardio }
        let emptyReport = { (issues: [PlanQualityReport.Finding], limitations: [PlanQualityReport.Finding]) in
            PlanQualityReport(
                issues: issues, limitations: limitations, weeklyExerciseCount: 0, coveredMajorMuscles: [],
                coveredPatterns: [], estimatedSessionMinutes: []
            )
        }
        guard !selections.isEmpty else { return emptyReport([], []) }

        var pool: [ExerciseTemplateSpec] = []
        var seenNames = Set<String>()
        for selection in selections {
            for spec in PlanGenerator.strengthPool(
                for: selection, baselineBands: input.baselineBands, equipmentProfile: input.equipmentProfile
            ) where seenNames.insert(spec.name).inserted {
                pool.append(spec)
            }
        }
        let poolNames = Set(pool.map(\.name))
        let strengthDays = result.days.filter { !$0.spec.exercises.contains(where: \.isCardio) }
        guard !strengthDays.isEmpty else {
            // Kein Kraft-Tag generiert: leerer Pool = Katalog-Einschraenkung, sonst Generator-Fehler.
            return pool.isEmpty
                ? emptyReport([], [.init(code: "emptyPool", detail: "kein Uebungs-Pool fuer diese Auswahl")])
                : emptyReport([.init(code: "emptyPlan", detail: "kein Kraft-Tag trotz nicht-leerem Pool")], [])
        }
        // EMOM-Finisher sind ein eigenes Format (1 Satz x 12, Zeitdeckel statt Pausen):
        // nur Pool-/Katalog-Pruefungen, keine Satz-/Pausen-/Budget-/Abdeckungs-Pruefung.
        let workingDays = strengthDays.filter { $0.spec.timeFormat == nil }
        let budgetSeconds = (selections.map(\.sessionDurationMinutes).max() ?? 0) * 60

        var issues: [PlanQualityReport.Finding] = []
        var limitations: [PlanQualityReport.Finding] = []
        var usedTemplates: [ExerciseTemplateSpec] = []
        // Der Generator rechnet den EMOM-Finisher als Abdeckung mit (Muskeln wie Muster).
        var coverageTemplates: [ExerciseTemplateSpec] = []
        var sessionMinutes: [Int] = []

        let requestedDays = selections.reduce(0) { $0 + $1.daysPerWeek }
        if !pool.isEmpty, strengthDays.count != requestedDays {
            issues.append(.init(code: "dayCountMismatch", detail: "\(strengthDays.count) Kraft-Tage statt \(requestedDays)"))
        }

        for day in strengthDays {
            let label = day.spec.name
            let exercises = day.spec.exercises
            let isWorkingDay = day.spec.timeFormat == nil
            if exercises.isEmpty, !pool.isEmpty {
                issues.append(.init(code: "emptyDay", detail: "\(label): keine Uebungen trotz nicht-leerem Pool"))
            }
            let names = exercises.map(\.name)
            if Set(names).count != names.count {
                issues.append(.init(code: "duplicateInDay", detail: "\(label): Uebung doppelt"))
            }
            var seconds = 0
            for exercise in exercises {
                guard let template = ExerciseLibraryData.byName[exercise.name] else {
                    issues.append(.init(code: "unknownExercise", detail: "\(label): \(exercise.name) nicht im Katalog"))
                    continue
                }
                if template.planPattern == .stretch {
                    issues.append(.init(code: "stretchAsWorkingSet", detail: "\(label): \(exercise.name)"))
                } else if !poolNames.contains(exercise.name) {
                    issues.append(.init(
                        code: "notInPool",
                        detail: "\(label): \(exercise.name) verletzt Equipment/Baseline/Gate oder ist Konditionierung trotz Kraft-Alternative"
                    ))
                }
                coverageTemplates.append(template)
                guard isWorkingDay else { continue }
                usedTemplates.append(template)
                seconds += exercise.sets * (exercise.restSeconds + 30) + 20
                if template.isTimeBased {
                    if exercise.repsMin < 10 || exercise.repsMax > 120 {
                        issues.append(.init(code: "holdOutOfRange", detail: "\(label): \(exercise.name) Haltezeit \(exercise.repsMin)-\(exercise.repsMax)s"))
                    }
                } else if exercise.repsMax > 30 {
                    issues.append(.init(code: "repsOutOfRange", detail: "\(label): \(exercise.name) \(exercise.repsMin)-\(exercise.repsMax) Wdh."))
                }
                if exercise.repsMax <= exercise.repsMin {
                    issues.append(.init(code: "noProgressionRange", detail: "\(label): \(exercise.name) ohne Wdh.-Bereich"))
                }
                if !(30...240).contains(exercise.restSeconds) {
                    issues.append(.init(code: "restOutOfRange", detail: "\(label): \(exercise.name) Pause \(exercise.restSeconds)s"))
                }
                if exercise.targetRir < 0 || exercise.targetRir > 4 {
                    issues.append(.init(code: "rirOutOfRange", detail: "\(label): \(exercise.name) RIR \(exercise.targetRir)"))
                }
                if !(1...6).contains(exercise.sets) {
                    issues.append(.init(code: "setsOutOfRange", detail: "\(label): \(exercise.name) \(exercise.sets) Saetze"))
                }
            }
            guard isWorkingDay else { continue }
            // Eine einzelne Uebung darf das Budget ueberschreiten (Mindestinhalt eines Tages).
            if exercises.count > 1, seconds > budgetSeconds {
                issues.append(.init(code: "overBudget", detail: "\(label): ~\(seconds / 60) Min. > \(budgetSeconds / 60) Min. Budget"))
            }
            sessionMinutes.append(seconds / 60)
        }

        let coveredMuscles = Set(coverageTemplates.map(\.primaryMuscle))
        let coveredPatterns = Set(coverageTemplates.map(\.planPattern))
        let coveredMajors = coveredMuscles.intersection(majorMuscles)

        if selections.count == 1, !workingDays.isEmpty {
            let goal = input.trainingGoal ?? .functional
            let dayNames = workingDays.map { $0.spec.exercises.map(\.name) }
            let canReplace = PlanGenerator.replaceablePosition(in: dayNames, goal: goal) != nil
            // Gleiche Rechnung wie `ensureWeeklyMuscleCoverage`, konservativ (Endzustand):
            // ein Tag mit Platz fuer einen weiteren 2-Satz-Zusatz haette ergaenzt werden koennen.
            let hasSpareBudget = workingDays.contains { day in
                guard let first = day.spec.exercises.first else { return false }
                let sets = day.spec.exercises.map(\.sets).max() ?? first.sets
                let fullCost = sets * (first.restSeconds + 30) + 20
                let minCost = 2 * (first.restSeconds + 30) + 20
                return budgetSeconds - day.spec.exercises.count * fullCost >= minCost
            }

            let poolMuscles = Set(pool.map(\.primaryMuscle))
            for muscle in majorMuscles where !poolMuscles.contains(muscle) {
                limitations.append(.init(code: "poolLacksMuscle", detail: "\(muscle.rawValue): keine Uebung fuer dieses Equipment/diese Stufe im Katalog"))
            }
            for muscle in majorMuscles where poolMuscles.contains(muscle) && !coveredMajors.contains(muscle) {
                let detail = "\(muscle.rawValue) fehlt bei \(usedTemplates.count) Wochenuebungen"
                if hasSpareBudget || canReplace {
                    issues.append(.init(code: "missingMuscle", detail: detail))
                } else {
                    limitations.append(.init(code: "timeTooShortForMuscle", detail: detail))
                }
            }

            let poolPatterns = Set(pool.map(\.planPattern))
            for pattern in PlanMovementPattern.fundamentals where !poolPatterns.contains(pattern) {
                limitations.append(.init(code: "poolLacksPattern", detail: "\(pattern.rawValue): keine Uebung fuer dieses Equipment/diese Stufe im Katalog"))
            }
            for pattern in PlanMovementPattern.fundamentals where poolPatterns.contains(pattern) && !coveredPatterns.contains(pattern) {
                let detail = "\(pattern.rawValue) fehlt bei \(usedTemplates.count) Wochenuebungen"
                if canReplace {
                    issues.append(.init(code: "missingPattern", detail: detail))
                } else {
                    limitations.append(.init(code: "timeTooShortForPattern", detail: detail))
                }
            }
        }

        return PlanQualityReport(
            issues: issues, limitations: limitations, weeklyExerciseCount: usedTemplates.count,
            coveredMajorMuscles: coveredMajors, coveredPatterns: coveredPatterns,
            estimatedSessionMinutes: sessionMinutes
        )
    }
}
