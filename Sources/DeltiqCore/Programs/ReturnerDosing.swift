import Foundation

/// #318 Punkt 4: die Dosierung fuer Wiedereinsteiger (`ExperienceTrack.returner`) - EINE Regel fuer Generator-Plaene
/// (`PlanGenerator.strengthVolume`) und Vorlagen-Plaene (`ResolvedPlanSelection.withReturnerDosing`): ein Satz
/// weniger (nie unter zwei) und eine Wiederholung mehr Reserve (RIR, hoechstens 4). Ergaenzt die Lastdosierung des
/// `ComebackAdvisor` (die Last der ersten Einheiten), ersetzt sie nicht.
///
/// Vorher bekamen nur Generator-Plaene diese Dosierung - ein Wiedereinsteiger, der eine Vorlage waehlte, trainierte
/// vom ersten Tag an das volle Volumen. Die Regel ist bewusst nur ein Abzug und nie ein Aufschlag: eine Uebung mit
/// nur einem Satz bleibt bei einem Satz, eine mit RIR 4 oder mehr behaelt ihren Wert.
public enum ReturnerDosing {
    public static let rirBuffer: Float = 1.0
    public static let maxRIR: Float = 4.0

    /// Ein Satz weniger, aber nie unter zwei - und nie MEHR als vorher (eine Ein-Satz-Uebung bleibt eine).
    public static func sets(_ sets: Int) -> Int {
        sets > 2 ? sets - 1 : sets
    }

    /// Eine Wiederholung mehr Reserve, gedeckelt bei `maxRIR` - und nie weniger als vorher.
    public static func reserve(_ rir: Float) -> Float {
        max(rir, min(maxRIR, rir + rirBuffer))
    }

    /// Nur Arbeitssaetze von Krafttraining: Cardio sowie Aufwaermen/Ausklang haben weder "Saetze" noch RIR im
    /// Sinn dieser Regel (und die Progression ueberspringt sie ebenfalls).
    public static func apply(to spec: ExerciseSpec) -> ExerciseSpec {
        guard !spec.isCardio, spec.role == .workingSet else { return spec }
        return spec.withSets(sets(spec.sets)).withTargetRir(reserve(spec.targetRir))
    }
}

extension DaySpec {
    /// Ein Tag mit gewoehnlichen Saetzen x Wiederholungen: kein Zeitformat (AMRAP/EMOM/Auf Zeit/Zirkel/Intervalle -
    /// dort bestimmt das Format die Dauer, nicht Satz und RIR) und mindestens ein Kraft-Arbeitssatz. Nur dort
    /// greifen `ReturnerDosing` und die Dosierungs-Erklaerung (`DosingExplanation`).
    var hasPlainSets: Bool {
        timeFormat == nil && exercises.contains { !$0.isCardio && $0.role == .workingSet }
    }
}
