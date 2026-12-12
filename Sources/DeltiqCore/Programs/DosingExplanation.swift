import Foundation

/// #318 Punkt 6: die lokalisierten Saetze, die beim Planerstellen erklaeren, WARUM ein Plan seine Saetze,
/// Wiederholungen, Pausen und Reserve (RIR) hat. Bisher erklaerte der Generator nur die Wochenverteilung
/// (`PlanGenerator.Result.explanationKey`); zu Dosierung und Progression sagte weder ein Generator- noch ein
/// Vorlagen-Plan etwas.
///
/// Core loest keine Texte auf (kein `Bundle.module`): geliefert werden Schluessel, DeltiqUI loest sie auf
/// (`String(localized: String.LocalizationValue(key), bundle: .module)`) - wie bei `explanationKey`.
///
/// Die Saetze nennen nur die RICHTUNG je Ziel (wenige/mittlere/viele Wiederholungen, lange/kurze Pausen),
/// keine Zahlen. Grund: Generator-Plaene folgen `PlanGenerator.strengthVolume` je Ziel exakt, die handgepflegten
/// Vorlagen weichen im Einzelnen ab (z.B. tragen Kraft-Vorlagen im Schnitt kein kleineres Ziel-RIR als
/// Muskelaufbau-Vorlagen). Eine Zahl im Text waere fuer Vorlagen schlicht falsch. Fuer die Generator-Richtung
/// pinnt `DosingExplanationTests`, dass der Text zu `strengthVolume` passt.
public enum DosingExplanation {

    /// Ein Satz je Dosierungsprofil. `.functional` und `.hybrid` teilen sich das Basis-Volumen des Generators
    /// (`strengthVolume`) und damit den Satz.
    public static func goalKey(for goal: TrainingGoal) -> String {
        switch goal {
        case .strength:             return "plan.dosing.strength"
        case .hypertrophy:          return "plan.dosing.hypertrophy"
        case .weightLoss:           return "plan.dosing.weightLoss"
        case .endurance:            return "plan.dosing.endurance"
        case .functional, .hybrid:  return "plan.dosing.balanced"
        }
    }

    /// Erklaert die Progressionsschwelle: gilt fuer Generator- UND Vorlagen-Plaene, weil `ProgressionEvaluator`
    /// die Schwelle aus dem Ziel-RIR der einzelnen Uebung nimmt.
    public static let reserveKey = "plan.dosing.reserve"

    /// Nur fuer Wiedereinsteiger: ein Satz weniger, ein RIR mehr (`ReturnerDosing`).
    public static let returnerKey = "plan.dosing.returner"

    /// #318 Punkt 9: dieselbe Dosis fuer alle, die im Start-Check eine sanfte erste Woche wuenschen - und KEIN
    /// Wiedereinsteiger sind (fuer die steht schon `returnerKey`; die Dosis wird nur einmal angewendet).
    public static let gentleStartKey = "plan.dosing.gentleStart"

    /// #318 Punkt 11: einzelne Uebungen sind vorsichtiger dosiert, weil der Start-Check fuer ihre Muskelgruppe "sehr
    /// niedrig" ergab (`ReturnerDosing.applyingBaseline`). Nur wenn mindestens eine Uebung des gezeigten Plans betroffen
    /// ist und KEIN Plan-Satz (Wiedereinstieg/sanfter Start) schon dieselbe Dosis erklaert. Der Text verspricht kein Ende
    /// der Dosierung - sie bleibt, bis der Plan angepasst wird.
    public static let baselineKey = "plan.dosing.baseline"

    /// Schwerpunkt-Fokus wurde erfolgreich angewendet (Unterkörper).
    public static let focusLowerBodyKey = "plan.dosing.focus.lowerBody"
    /// Schwerpunkt-Fokus wurde erfolgreich angewendet (Oberkörper).
    public static let focusUpperBodyKey = "plan.dosing.focus.upperBody"
    /// Schwerpunkt-Fokus wurde angefordert, aber nicht angewendet (exempt oder kein Tausch moeglich).
    public static let focusUnavailableKey = "plan.dosing.focus.unavailable"

    /// Alle Schluessel, die diese Datei liefern kann - Grundlage des Katalog-Abdeckungstests.
    public static let allKeys: [String] =
        Array(Set(TrainingGoal.allCases.map { DosingExplanation.goalKey(for: $0) })).sorted()
            + [reserveKey, returnerKey, gentleStartKey, baselineKey,
               focusLowerBodyKey, focusUpperBodyKey, focusUnavailableKey]

    /// `baselineDosing`: ob die Baseline-Dosierung im gezeigten Plan eine Uebung betrifft
    /// (`ReturnerDosing.baselineDoses`); der Plan-Satz geht vor - die Dosis wird nur einmal angewendet und erklaert.
    public static func keys(
        goal: TrainingGoal, experienceTrack: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity? = nil,
        baselineDosing: Bool = false
    ) -> [String] {
        var keys = [goalKey(for: goal), reserveKey]
        if experienceTrack == .returner {
            keys.append(returnerKey)
        } else if ReturnerDosing.applies(track: experienceTrack, firstWeekIntensity: firstWeekIntensity) {
            keys.append(gentleStartKey)
        } else if baselineDosing {
            keys.append(baselineKey)
        }
        return keys
    }

    /// Generator-Plan: dasselbe Ziel wie `PlanGenerator.generate` (`trainingGoal ?? .functional`). Ein reiner
    /// Cardio-Plan hat keine Saetze/Wiederholungen/RIR zu erklaeren und bekommt nichts. `days`: die gezeigten Tage -
    /// aus ihnen ergibt sich, ob die Baseline-Dosierung eine Uebung betrifft (ohne Tage: nein).
    public static func keys(for input: PlanGeneratorInput, days: [DaySpec] = []) -> [String] {
        guard input.selections.contains(where: { !$0.kind.isCardio }) else { return [] }
        var result = keys(
            goal: input.trainingGoal ?? .functional, experienceTrack: input.experienceTrack,
            firstWeekIntensity: input.firstWeekIntensity,
            baselineDosing: ReturnerDosing.baselineDoses(
                days, bands: input.baselineBands, track: input.experienceTrack, firstWeekIntensity: input.firstWeekIntensity
            )
        )
        switch input.trainingFocus {
        case .some(.lowerBody): result.append(focusLowerBodyKey)
        case .some(.upperBody): result.append(focusUpperBodyKey)
        default: break
        }
        return result
    }

    /// Vorlagen-Vorschau: das erste (Haupt-)Ziel aus `ProgramTemplate.targetGoals`. Zeitformat-Vorlagen
    /// (AMRAP/EMOM/...) und reine Cardio-Vorlagen haben keine Saetze x Wiederholungen zu erklaeren. `selection`: die
    /// gezeigte, schon dosierte Auswahl - mit `bands` ergibt sich daraus, ob die Baseline-Dosierung eine Uebung betrifft.
    public static func keys(
        for template: ProgramTemplate, experienceTrack: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity? = nil,
        selection: ResolvedPlanSelection? = nil, bands: BaselineBands? = nil
    ) -> [String] {
        guard template.days.contains(where: \.hasPlainSets) else { return [] }
        var result = keys(
            goal: template.targetGoals.first ?? .hypertrophy, experienceTrack: experienceTrack,
            firstWeekIntensity: firstWeekIntensity,
            baselineDosing: selection.map {
                ReturnerDosing.baselineDoses(
                    $0.days, bands: bands, track: experienceTrack, firstWeekIntensity: firstWeekIntensity
                )
            } ?? false
        )
        if let selection {
            let focus = selection.trainingFocus
            switch selection.focusOutcome {
            case .applied:
                result.append(focus == .lowerBody ? focusLowerBodyKey : focusUpperBodyKey)
            case .exempt, .nothingCompatible:
                if focus != .balanced { result.append(focusUnavailableKey) }
            case .notRequested:
                break
            }
        }
        return result
    }
}
