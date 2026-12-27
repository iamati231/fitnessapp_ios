import Foundation

/// Phase 3 / Phase 4: bewertet, WIE GUT ein generierter Plan
/// ist - nicht nur, ob die richtige Tagesanzahl herauskam. Reine Funktion ohne
/// Zustand, bewertet gegen denselben Uebungspool, den `PlanGenerator` nutzt
/// (`PlanGenerator.strengthPool`): Equipment, Baseline-Band, Deaktivierung,
/// `equipmentRequirement`, Dehnung und Konditionierung stecken so in EINER Pruefung.
///
/// Review PR #317: Abdeckung (`PlanMuscleCoverage`: direkt / relevant indirekt / fehlend, je Trainingsziel
/// verschieden streng) und Zeit (`PlanTimeEstimate`) sind EINE Rechnung fuer Generator, Analyzer und
/// `PlanMatchmaker`.
///
/// Ergebnis-Semantik (fuer die Phase-4-Matrix):
/// - `issues` und `limitations` leer -> `.pass`
/// - nur `limitations` (Zeitbudget zu klein fuer volle Abdeckung, oder der Katalog
///   hat fuer Equipment/Stufe keine Uebung fuer eine Muskelgruppe/ein Muster, oder eine
///   kuratierte Vorlage trainiert es nicht direkt)
///   -> `.conflict`: weder Generator noch Katalog koennen es besser, der Nutzer muss
///   es sehen
/// - sonst -> `.fail`: der Generator haette es besser machen koennen
public struct PlanQualityReport: Sendable {
    public struct Finding: Sendable, Hashable {
        public let code: String
        public let detail: String
        /// Nur bei Abdeckungs-Befunden (fehlende Muskelgruppe/fehlendes Grundmuster) gesetzt -
        /// `PlanCoverageNotice` macht daraus den nutzersichtbaren Hinweis.
        public let subject: PlanCoverageNotice.Subject?

        init(code: String, detail: String, subject: PlanCoverageNotice.Subject? = nil) {
            self.code = code
            self.detail = detail
            self.subject = subject
        }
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
    /// Hauptmuskelgruppen mit DIREKTER Kraftlast (Primaermuskel einer Arbeitsuebung; Aufwaermen,
    /// Dehnung, Cardio und reine Konditionierung zaehlen nicht).
    public let coveredMajorMuscles: Set<MuscleGroup>
    /// Hauptmuskelgruppen, die NUR indirekt belastet werden (Sekundaermuskel einer Mehrgelenksuebung).
    public let indirectMajorMuscles: Set<MuscleGroup>
    public let coveredPatterns: Set<PlanMovementPattern>
    /// Geschaetzte Dauer je Krafttag in Minuten (`PlanTimeEstimate`); Tage ohne verlaessliche Schaetzung fehlen.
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
    private static let majorMuscles = PlanMuscleCoverage.majorMuscles

    /// Wochen-Abdeckung (Muskeln/Muster) wird nur bei GENAU EINER Kraft-Selection
    /// bewertet - der Generator repariert pro Selection, bei mehreren Selections ist
    /// ein `DaySpec` ohne Herkunfts-ID keiner mehr eindeutig zuzuordnen (siehe
    /// `PlanGenerator.matchingSelection`). Alle Uebungs-/Tages-Pruefungen laufen immer.
    /// Ausdauer-Selections (Laufen/Radfahren) werden separat gegen ihre Tage geprueft
    /// (Phase 4): Tagesanzahl je Sportart, Sportart-Kennzeichnung, Dauer-/Streckenziel.
    public static func analyze(_ result: PlanGenerator.Result, input: PlanGeneratorInput) -> PlanQualityReport {
        // P0 Onboarding-Planempfehlung: Erholungstage gehoeren zu keiner Selection - Tagesanzahl, Pool-, Dosierungs- und
        // Abdeckungspruefung der Kraft-/Cardio-Tage sehen nur die harten Tage; die Erholungstage prueft `recoveryFindings`.
        let training = PlanGenerator.Result(
            days: result.days.filter { !ActiveRecoveryDay.isRecoveryDay($0.spec) }, explanationKey: result.explanationKey
        )
        let strength = analyzeStrength(training, input: input)
        let cardio = cardioFindings(training, input: input)
        return PlanQualityReport(
            issues: strength.issues + cardio.issues + recoveryFindings(result, input: input),
            limitations: strength.limitations + cardio.limitations,
            weeklyExerciseCount: strength.weeklyExerciseCount, coveredMajorMuscles: strength.coveredMajorMuscles,
            indirectMajorMuscles: strength.indirectMajorMuscles, coveredPatterns: strength.coveredPatterns,
            estimatedSessionMinutes: strength.estimatedSessionMinutes
        )
    }

    /// Erholungstage (`ActiveRecoveryDay`): so viele wie `input.activeRecoveryDays` verlangt, jeder mit bekannten, fuer
    /// die Baseline ausfuehrbaren und wirklich LEICHTEN Uebungen (hoechstens 3 Saetze, mindestens RIR 3) - sonst waere
    /// der "Erholungstag" ein versteckter harter Tag.
    private static func recoveryFindings(
        _ result: PlanGenerator.Result, input: PlanGeneratorInput
    ) -> [PlanQualityReport.Finding] {
        let recovery = result.days.map(\.spec).filter(ActiveRecoveryDay.isRecoveryDay)
        let requested = max(input.activeRecoveryDays ?? 0, 0)
        var issues: [PlanQualityReport.Finding] = []
        // Ein ganz leerer Plan ist schon als `emptyPlan`/`emptyPool` gemeldet - kein zweiter Befund dazu.
        if !result.days.isEmpty, recovery.count != requested {
            issues.append(.init(code: "recoveryDayCountMismatch", detail: "\(recovery.count) Erholungstage statt \(requested)"))
        }
        for day in recovery {
            if day.exercises.isEmpty { issues.append(.init(code: "emptyDay", detail: day.name)) }
            for exercise in day.exercises {
                guard let template = ExerciseLibraryData.byName[exercise.name] else {
                    issues.append(.init(code: "unknownExercise", detail: "\(day.name): \(exercise.name) nicht im Katalog"))
                    continue
                }
                if let minBand = template.effectiveBaselineMinBand, let bands = input.baselineBands,
                   !bands.band(for: template.primaryMuscle).meetsMinimum(minBand) {
                    issues.append(.init(code: "bandViolation", detail: "\(day.name): \(exercise.name) braucht Band \(minBand.rawValue)"))
                }
                if exercise.sets > 3 || exercise.targetRir < 3 {
                    issues.append(.init(code: "recoveryDayTooHard", detail: "\(day.name): \(exercise.name) \(exercise.sets) Saetze, RIR \(exercise.targetRir)"))
                }
            }
        }
        return issues
    }

    private static func cardioFindings(
        _ result: PlanGenerator.Result, input: PlanGeneratorInput
    ) -> (issues: [PlanQualityReport.Finding], limitations: [PlanQualityReport.Finding]) {
        let selections = input.selections.filter { $0.kind.isCardio }
        guard !selections.isEmpty else { return ([], []) }
        let cardioDays = result.days.map(\.spec).filter { $0.exercises.contains(where: \.isCardio) }
        var issues: [PlanQualityReport.Finding] = []
        let allowedKinds = Set(selections.map(\.kind))
        for kind in TrainingTypeKind.allCases where allowedKinds.contains(kind) {
            let requested = selections.filter { $0.kind == kind }.reduce(0) { $0 + $1.daysPerWeek }
            let actual = cardioDays.filter { $0.enduranceSportKind == kind }.count
            if actual != requested {
                issues.append(.init(code: "cardioDayCountMismatch", detail: "\(kind.rawValue): \(actual) Tage statt \(requested)"))
            }
        }
        for day in cardioDays {
            if let sport = day.enduranceSportKind, !allowedKinds.contains(sport) {
                issues.append(.init(code: "cardioSportMismatch", detail: "\(day.name): \(sport.rawValue) nicht gewaehlt"))
            } else if day.enduranceSportKind == nil {
                issues.append(.init(code: "cardioSportMismatch", detail: "\(day.name): ohne Sportart"))
            }
            // Ohne Zeitformat braucht jede Cardio-Uebung ein Dauer- oder Streckenziel, sonst
            // zeigt die UI einen Lauf ohne jede Vorgabe.
            guard day.timeFormat == nil else { continue }
            for exercise in day.exercises where exercise.isCardio {
                if (exercise.targetDurationMinutes ?? 0) <= 0, (exercise.targetDistanceKm ?? 0) <= 0 {
                    issues.append(.init(code: "cardioWithoutTarget", detail: "\(day.name): \(exercise.name)"))
                }
            }
        }
        return (issues, [])
    }

    private static func analyzeStrength(_ result: PlanGenerator.Result, input: PlanGeneratorInput) -> PlanQualityReport {
        let selections = input.selections.filter { !$0.kind.isCardio }
        let emptyReport = { (issues: [PlanQualityReport.Finding], limitations: [PlanQualityReport.Finding]) in
            PlanQualityReport(
                issues: issues, limitations: limitations, weeklyExerciseCount: 0, coveredMajorMuscles: [],
                indirectMajorMuscles: [], coveredPatterns: [], estimatedSessionMinutes: []
            )
        }
        guard !selections.isEmpty else { return emptyReport([], []) }

        var pool: [ExerciseTemplateSpec] = []
        var seenNames = Set<String>()
        for selection in selections {
            for spec in PlanGenerator.strengthPool(
                for: selection, baselineBands: input.baselineBands, safetyStatus: input.baselineSafetyStatus,
                equipmentProfile: input.equipmentProfile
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
        let goal = input.trainingGoal ?? .functional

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
                seconds += PlanTimeEstimate.strengthSeconds(of: exercise)
                if exercise.isTimeBased {
                    if exercise.repsMin < 10 || exercise.repsMax > 120 {
                        issues.append(.init(code: "holdOutOfRange", detail: "\(label): \(exercise.name) Haltezeit \(exercise.repsMin)-\(exercise.repsMax)s"))
                    }
                } else {
                    if exercise.repsMax > 30 {
                        issues.append(.init(code: "repsOutOfRange", detail: "\(label): \(exercise.name) \(exercise.repsMin)-\(exercise.repsMax) Wdh."))
                    }
                    if let problem = goal.prescriptionProblem(
                        repsMax: exercise.repsMax, restSeconds: exercise.restSeconds, targetRir: exercise.targetRir
                    ) {
                        issues.append(.init(code: "prescriptionOffGoal", detail: "\(label): \(exercise.name) \(problem) (Ziel \(goal.rawValue))"))
                    }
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

        let coverage = PlanMuscleCoverage(templates: coverageTemplates)
        let coveredMajors = coverage.direct.intersection(majorMuscles)
        let indirectMajors = coverage.indirect.intersection(majorMuscles)
        let coveredPatterns = Set(coverageTemplates.filter(PlanMuscleCoverage.isStrengthStimulus).map(\.planPattern))

        if selections.count == 1, let selection = selections.first, !workingDays.isEmpty {
            // Der Generator selbst sagt, ob er im Endzustand noch eine Luecke schliessen koennte (gleiche
            // Reparatur-Schritte, gleiche Zeitrechnung): dann FAIL, sonst begrenzen Zeit/Katalog den Plan.
            let strengthPool = pool.filter(PlanMuscleCoverage.isStrengthStimulus)
            let gaps = PlanGenerator.repairableGaps(
                days: strengthDays.map(\.spec), pool: pool, goal: goal, selection: selection, track: input.experienceTrack,
                firstWeekIntensity: input.firstWeekIntensity, baselineBands: input.baselineBands
            )

            // Reine Konditionierung ist keine Krafttrainings-Abdeckung: ein Muskel, den der Pool nur ueber
            // Burpees & Co. erreicht, hat fuer den Nutzer KEINE Krafttrainings-Uebung im Katalog.
            let poolMuscles = Set(strengthPool.map(\.primaryMuscle))
            for muscle in majorMuscles {
                let satisfied = coverage.isSatisfied(muscle, goal: goal)
                if !poolMuscles.contains(muscle) {
                    if !satisfied {
                        limitations.append(.init(
                            code: "poolLacksMuscle", detail: "\(muscle.rawValue): keine Uebung fuer dieses Equipment/diese Stufe im Katalog",
                            subject: .muscle(muscle)
                        ))
                    }
                } else if coverage.load(of: muscle) != .direct {
                    let load = coverage.load(of: muscle) == .indirect ? "nur indirekt" : "fehlt"
                    let detail = "\(muscle.rawValue) \(load) bei \(usedTemplates.count) Wochenuebungen"
                    if gaps.muscles.contains(muscle) {
                        issues.append(.init(code: "missingMuscle", detail: detail))
                    } else if !satisfied {
                        limitations.append(.init(code: "timeTooShortForMuscle", detail: detail, subject: .muscle(muscle)))
                    }
                }
            }

            let poolPatterns = Set(strengthPool.map(\.planPattern))
            for pattern in goal.requiredPatterns {
                if !poolPatterns.contains(pattern) {
                    limitations.append(.init(
                        code: "poolLacksPattern", detail: "\(pattern.rawValue): keine Uebung fuer dieses Equipment/diese Stufe im Katalog",
                        subject: .pattern(pattern)
                    ))
                } else if !coveredPatterns.contains(pattern) {
                    let detail = "\(pattern.rawValue) fehlt bei \(usedTemplates.count) Wochenuebungen"
                    if gaps.patterns.contains(pattern) {
                        issues.append(.init(code: "missingPattern", detail: detail))
                    } else {
                        limitations.append(.init(code: "timeTooShortForPattern", detail: detail, subject: .pattern(pattern)))
                    }
                }
            }
        }

        return PlanQualityReport(
            issues: issues, limitations: limitations, weeklyExerciseCount: usedTemplates.count,
            coveredMajorMuscles: coveredMajors, indirectMajorMuscles: indirectMajors, coveredPatterns: coveredPatterns,
            estimatedSessionMinutes: sessionMinutes
        )
    }

    /// Phase 4: Katalog-Pfad. Bewertet den aus einer `ProgramTemplate` aufgeloesten
    /// Plan (nach Equipment-Substitution UND Baseline-Substitution) gegen das Profil, das die
    /// Vorschau gesehen hat. Handgeschriebene Templates tragen weder Sessiondauer noch Pool:
    /// FAIL sind harte Defekte (Equipment verletzt, Baseline-Band verletzt, leerer/doppelter Tag,
    /// unbekannte Uebung, Dehnung als Arbeitssatz, unsinnige Saetze/Pausen/RIR/Haltezeit);
    /// Limitierungen (CONFLICT) sind unbestaetigtes Equipment, durch die Baseline entfernte
    /// Uebungen und Hauptmuskelgruppen/Grundmuster, die das Template nicht (direkt) trainiert.
    /// Zeitformat-Tage (AMRAP/EMOM/Zirkel) tragen ihre eigene Semantik: dort keine Satz-/Wdh.-/
    /// Pausen-Pruefung.
    ///
    /// Review PR #317: nur ARBEITSSAETZE zaehlen als Abdeckung (Aufwaermen, Ausklang, Dehnung, Cardio und
    /// reine Konditionierung nicht), und nur direkte Last deckt eine Muskelgruppe voll ab - ein Muskel,
    /// der nur als Sekundaermuskel mitlaeuft, ist `templateIndirectOnlyMuscle`, sobald `goal` ihn direkt
    /// verlangt (`TrainingGoal.directlyRequiredMuscles`); fehlt er ganz, `templateLacksMuscle`.
    /// `goal` `nil` = Ziel unbekannt: gleiche Muskel-/Muster-Anforderung wie `.hybrid`, indirekte Last genuegt.
    ///
    /// `sessionBudgetMinutes`: die vom Nutzer VORGEGEBENE Einheitsdauer (nil = keine Vorgabe, dann
    /// gibt es kein Budget zu bewerten). Eine angebotene Vorlage, deren Tag (`PlanTimeEstimate`)
    /// das Budget ueberschreitet, ist ein FAIL (`overBudget`), ebenso ein Tag ohne verlaessliche
    /// Schaetzung (`unestimableDuration`): der `PlanMatchmaker` haette sie bei gegebener Dauer nicht
    /// anbieten duerfen - anders als beim Builder gibt es hier keine Ausnahme fuer Tage mit nur einer
    /// Uebung, eine Vorlage ist nicht an das Budget anpassbar.
    public static func analyze(
        resolved selection: ResolvedPlanSelection, requestedDays: Int,
        profile: UserEquipmentProfile, bands: BaselineBands, sessionBudgetMinutes: Int? = nil,
        goal: TrainingGoal? = nil
    ) -> PlanQualityReport {
        var issues: [PlanQualityReport.Finding] = []
        var limitations: [PlanQualityReport.Finding] = []
        let days = selection.days
        if days.isEmpty {
            issues.append(.init(code: "emptyPlan", detail: "\(selection.templateID): keine Tage"))
        } else if days.count != requestedDays {
            issues.append(.init(code: "dayCountMismatch", detail: "\(days.count) Tage statt \(requestedDays)"))
        }

        var workingTemplates: [ExerciseTemplateSpec] = []
        var coverageTemplates: [ExerciseTemplateSpec] = []
        var sessionMinutes: [Int] = []
        // Ein durch die Baseline geleerter Tag ist KEIN Generatorfehler: die Vorschau zeigt
        // ihn als kritischen `BaselineConflict` und blockiert die Uebernahme.
        let blockedDayNames = Set(selection.baselineConflicts.filter(\.isCritical).map(\.dayName))
        for day in days {
            let label = day.name
            let names = day.exercises.map(\.name)
            if names.isEmpty {
                if blockedDayNames.contains(label) {
                    limitations.append(.init(code: "baselineEmptiesDay", detail: label))
                } else {
                    issues.append(.init(code: "emptyDay", detail: label))
                }
            }
            let hasOwnFormat = day.timeFormat != nil
            // Aufwaerm-/Ausklang-Eintraege gleichen Namens ("Warm-Up Walk") und Zeitformate mit
            // Links-/Rechts-Paaren (Kettlebell Windmill) sind gewollt - nur Arbeitssaetze zaehlen.
            let workingNames = day.exercises.filter { $0.role == .workingSet }.map(\.name)
            if !hasOwnFormat, Set(workingNames).count != workingNames.count {
                issues.append(.init(code: "duplicateInDay", detail: "\(label): Uebung doppelt"))
            }
            for exercise in day.exercises {
                guard let template = ExerciseLibraryData.byName[exercise.name] else {
                    issues.append(.init(code: "unknownExercise", detail: "\(label): \(exercise.name) nicht im Katalog"))
                    continue
                }
                if exercise.role == .workingSet { coverageTemplates.append(template) }
                if template.planPattern == .stretch, exercise.role == .workingSet {
                    issues.append(.init(code: "stretchAsWorkingSet", detail: "\(label): \(exercise.name)"))
                }
                // Cardio-Eintraege nimmt `ExerciseAlternativeFinder.baselineSubstitute` bewusst aus.
                if !template.isCardio, let minBand = template.effectiveBaselineMinBand,
                   !bands.band(for: template.primaryMuscle).meetsMinimum(minBand) {
                    issues.append(.init(code: "bandViolation", detail: "\(label): \(exercise.name) braucht Band \(minBand.rawValue)"))
                }
                guard !hasOwnFormat, !exercise.isCardio, exercise.role == .workingSet else { continue }
                workingTemplates.append(template)
                if exercise.isTimeBased {
                    if exercise.repsMin < 10 || exercise.repsMax > 120 {
                        issues.append(.init(code: "holdOutOfRange", detail: "\(label): \(exercise.name) Haltezeit \(exercise.repsMin)-\(exercise.repsMax)s"))
                    }
                } else if exercise.repsMax > 30 {
                    issues.append(.init(code: "repsOutOfRange", detail: "\(label): \(exercise.name) \(exercise.repsMin)-\(exercise.repsMax) Wdh."))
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
            let estimated = PlanTimeEstimate.seconds(of: day)
            if !hasOwnFormat, let estimated { sessionMinutes.append(estimated / 60) }
            if let budget = sessionBudgetMinutes {
                if let estimated {
                    if estimated > budget * 60 {
                        issues.append(.init(code: "overBudget", detail: "\(label): ~\(estimated / 60) Min. > \(budget) Min. Vorgabe"))
                    }
                } else {
                    issues.append(.init(code: "unestimableDuration", detail: "\(label): Dauer nicht verlaesslich schaetzbar, passt nicht automatisch in \(budget) Min."))
                }
            }
        }

        // Dieselbe Pruefung wie Matching/Vorschau (`PlanEquipmentChecker`), jetzt auf den
        // FINALEN Tagen: die Baseline-Substitution darf kein ungeprueftes Equipment einfuehren.
        switch PlanEquipmentChecker.check(days: days, against: profile) {
        case .available:
            break
        case let .unavailable(gaps):
            issues.append(.init(code: "equipmentUnavailable", detail: gaps.prefix(3).map(\.exerciseName).joined(separator: ", ")))
        case let .unknown(gaps):
            limitations.append(.init(code: "equipmentUnknown", detail: gaps.prefix(3).map(\.exerciseName).joined(separator: ", ")))
        }
        for conflict in selection.baselineConflicts where !conflict.isCritical {
            limitations.append(.init(code: "baselineConflict", detail: "\(conflict.dayName): \(conflict.exerciseName) entfernt"))
        }

        let coverage = PlanMuscleCoverage(templates: coverageTemplates)
        let coveredPatterns = Set(coverageTemplates.filter(PlanMuscleCoverage.isStrengthStimulus).map(\.planPattern))
        let directlyRequired = goal?.directlyRequiredMuscles ?? TrainingGoal.hybrid.directlyRequiredMuscles
        for muscle in majorMuscles {
            switch coverage.load(of: muscle) {
            case .direct:
                break
            case .indirect:
                // `goal == nil`: Ziel unbekannt - indirekte Last genuegt, kein Hinweis.
                if goal != nil, directlyRequired.contains(muscle) {
                    limitations.append(.init(code: "templateIndirectOnlyMuscle", detail: muscle.rawValue, subject: .muscle(muscle)))
                }
            case .missing:
                limitations.append(.init(code: "templateLacksMuscle", detail: muscle.rawValue, subject: .muscle(muscle)))
            }
        }
        for pattern in (goal ?? .hybrid).requiredPatterns where !coveredPatterns.contains(pattern) {
            limitations.append(.init(code: "templateLacksPattern", detail: pattern.rawValue, subject: .pattern(pattern)))
        }
        return PlanQualityReport(
            issues: issues, limitations: limitations, weeklyExerciseCount: workingTemplates.count,
            coveredMajorMuscles: coverage.direct.intersection(majorMuscles),
            indirectMajorMuscles: coverage.indirect.intersection(majorMuscles), coveredPatterns: coveredPatterns,
            estimatedSessionMinutes: sessionMinutes
        )
    }
}
