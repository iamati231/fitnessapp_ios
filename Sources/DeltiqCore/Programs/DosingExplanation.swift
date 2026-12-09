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
    /// die Schwelle aus dem Ziel-RIR der einzelnen Uebung nimmt (#318 Punkt 1).
    public static let reserveKey = "plan.dosing.reserve"

    /// Nur fuer Wiedereinsteiger: ein Satz weniger, ein RIR mehr (`ReturnerDosing`).
    public static let returnerKey = "plan.dosing.returner"

    /// #318 Punkt 9: dieselbe Dosis fuer alle, die im Start-Check eine sanfte erste Woche wuenschen - und KEIN
    /// Wiedereinsteiger sind (fuer die steht schon `returnerKey`; die Dosis wird nur einmal angewendet).
    public static let gentleStartKey = "plan.dosing.gentleStart"

    /// Alle Schluessel, die diese Datei liefern kann - Grundlage des Katalog-Abdeckungstests.
    public static let allKeys: [String] =
        Array(Set(TrainingGoal.allCases.map { DosingExplanation.goalKey(for: $0) })).sorted()
            + [reserveKey, returnerKey, gentleStartKey]

    public static func keys(
        goal: TrainingGoal, experienceTrack: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity? = nil
    ) -> [String] {
        var keys = [goalKey(for: goal), reserveKey]
        if experienceTrack == .returner {
            keys.append(returnerKey)
        } else if ReturnerDosing.applies(track: experienceTrack, firstWeekIntensity: firstWeekIntensity) {
            keys.append(gentleStartKey)
        }
        return keys
    }

    /// Generator-Plan: dasselbe Ziel wie `PlanGenerator.generate` (`trainingGoal ?? .functional`). Ein reiner
    /// Cardio-Plan hat keine Saetze/Wiederholungen/RIR zu erklaeren und bekommt nichts.
    public static func keys(for input: PlanGeneratorInput) -> [String] {
        guard input.selections.contains(where: { !$0.kind.isCardio }) else { return [] }
        return keys(
            goal: input.trainingGoal ?? .functional, experienceTrack: input.experienceTrack,
            firstWeekIntensity: input.firstWeekIntensity
        )
    }

    /// Vorlagen-Vorschau: das erste (Haupt-)Ziel aus `ProgramTemplate.targetGoals`. Zeitformat-Vorlagen
    /// (AMRAP/EMOM/...) und reine Cardio-Vorlagen haben keine Saetze x Wiederholungen zu erklaeren.
    public static func keys(
        for template: ProgramTemplate, experienceTrack: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity? = nil
    ) -> [String] {
        guard template.days.contains(where: \.hasPlainSets) else { return [] }
        return keys(
            goal: template.targetGoals.first ?? .hypertrophy, experienceTrack: experienceTrack,
            firstWeekIntensity: firstWeekIntensity
        )
    }
}
