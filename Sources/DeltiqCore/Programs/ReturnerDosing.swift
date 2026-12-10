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

    /// #318 Punkt 9: EINE Entscheidung fuer Generator, Vorlagen und Erklaerungstext. Dosiert wird fuer Wiedereinsteiger
    /// ODER wer im Start-Check eine sanfte erste Woche wuenscht (`FirstWeekIntensity.veryEasy`) - nie doppelt: wer beides
    /// ist, bekommt die Regel einmal. `comfortablyChallenging` und `knowMyBody` aendern nichts. Der Wunsch gilt nur fuer
    /// den Plan, der aus dem Onboarding entsteht (dort wird er durchgereicht), nicht fuer spaetere Plaene.
    public static func applies(track: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity?) -> Bool {
        track == .returner || firstWeekIntensity == .veryEasy
    }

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

    // MARK: - Baseline-Dosierung (#318 Punkt 11)

    /// #318 Punkt 11: dieselbe Regel, aber nur fuer EINZELNE Uebungen - die, deren Hauptmuskel zu einer Bewegungsfamilie
    /// gehoert, die der Start-Check mit "sehr niedrig" (`BaselineBand.veryLow`) bewertet hat. `low`, `moderate`, `high`,
    /// `unknown` und "kein Test" (`nil`) dosieren nichts. Nur Kraft-Arbeitssaetze (kein Cardio, kein Aufwaermen/Ausklang);
    /// eine Uebung ohne Katalogeintrag (eigener Name) hat keinen Hauptmuskel und bleibt unveraendert.
    public static func baselineApplies(to spec: ExerciseSpec, bands: BaselineBands?) -> Bool {
        guard let bands, !spec.isCardio, spec.role == .workingSet,
              let muscle = ExerciseLibraryData.byName[spec.name]?.primaryMuscle
        else { return false }
        return bands.band(for: muscle) == .veryLow
    }

    /// Die Baseline-Dosierung einer Uebung: `apply(to:)` fuer betroffene Uebungen, sonst unveraendert. Die Aufrufer
    /// entscheiden, ob der TAG sie bekommt (gewoehnliche Saetze x Wiederholungen, siehe `DaySpec.hasPlainSets`) und ob die
    /// Plan-Dosierung (`applies(track:firstWeekIntensity:)`) schon gilt - dann wird NIE zusaetzlich reduziert.
    public static func applyingBaseline(to spec: ExerciseSpec, bands: BaselineBands?) -> ExerciseSpec {
        baselineApplies(to: spec, bands: bands) ? apply(to: spec) : spec
    }

    /// Ob die Baseline-Dosierung in `days` mindestens eine Uebung betrifft - Grundlage des Erklaerungstextes
    /// (`DosingExplanation.baselineKey`). Nie, wenn die Plan-Dosierung (Wiedereinsteiger/sanfte Woche) schon gilt: dort
    /// erklaert deren Satz die Dosis, und sie wird nur einmal angewendet.
    public static func baselineDoses(
        _ days: [DaySpec], bands: BaselineBands?, track: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity?
    ) -> Bool {
        guard !applies(track: track, firstWeekIntensity: firstWeekIntensity) else { return false }
        return days.contains { $0.hasPlainSets && $0.exercises.contains { baselineApplies(to: $0, bands: bands) } }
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
