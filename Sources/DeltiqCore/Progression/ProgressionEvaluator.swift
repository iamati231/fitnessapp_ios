import Foundation

/// Pure value-type-Algorithmus, der nach Abschluss einer Workout-Session
/// auswertet, ob das Gewicht fuer DIESE Uebung im naechsten Workout steigen,
/// gleich bleiben oder sinken soll. "Double Progression" mit dynamischer
/// RIR-Toleranz fuer Compound- vs. Isolation-Lifts.
///
/// Der Evaluator wird vom UI-Layer (DeltiqData/ProgressionApplicator)
/// gefuettert mit der `[ProgressionInputSet]`-Projektion aus den
/// `ExerciseLog`-Eintraegen einer einzelnen Uebung. Er trifft KEINE
/// SwiftData-Calls und ist daher 1:1 auf Windows-CI testbar.
public enum ProgressionEvaluator {

    /// Default-RIR-Schwellen pro Uebungs-Typ.
    ///
    /// **Semantik nach DEL-057-Fix:** `lastSet.rir >= safeRIRThreshold` =
    /// User hatte mindestens N Reps in Reserve, Set war also nicht am
    /// Versagen → Form war sicher → Gewicht im naechsten Workout
    /// erhoehen. Hohes RIR (mehr Reserve) = mehr Sicherheits-Puffer →
    /// Progression. Niedriges RIR (nah am Versagen) = User soll erst noch
    /// dieselbe Last bewaeltigen, BEVOR mehr drauf kommt.
    ///
    /// **Compound** (Kniebeuge, Kreuzheben, Bankdruecken etc.): grosserer
    /// Sicherheits-Puffer noetig → Threshold `>= 2`. Wer 12, 12, 12 Reps
    /// mit RIR 2 schafft, kann safe um den Schritt erhoehen.
    ///
    /// **Isolation** (Curls, Triceps-Extensions, Lateral-Raises): kleinere
    /// Last, weniger Verletzungs-Risiko → Threshold `>= 1`. Schon ein Rep
    /// in Reserve reicht, um sicher zu erhoehen.
    public static let defaultRIRForCompound: Float = 2
    public static let defaultRIRForIsolation: Float = 1

    /// Die EINE Stelle, die die Progressionsschwelle bestimmt (Auswertung UND Footer-Text).
    /// Prioritaet: 1. ausdruecklicher Plan-Override, 2. Ziel-RIR der Uebung, 3. Compound-/Isolation-Standard.
    /// Ein Kraftplan (Ziel-RIR 1) steigert so bei RIR >= 1, ein Abnehmen-Plan (Ziel-RIR 3) erst bei RIR >= 3 -
    /// vorher nahm die Schwelle das Ziel-RIR gar nicht zur Kenntnis (nur 2 bzw. 1).
    public static func requiredRIR(
        planOverride: Float?,
        exerciseTargetRIR: Float?,
        isCompound: Bool
    ) -> Float {
        planOverride ?? exerciseTargetRIR ?? (isCompound ? defaultRIRForCompound : defaultRIRForIsolation)
    }

    /// Ein Satz, der die untere Wiederholungsgrenze bis zum Versagen verfehlt hat (`rir <= 0`). Die EINE
    /// Definition hinter dem Abwaerts-Verdikt und hinter der Rueckkehr-Regel (`ComebackAdvisor`) - wer
    /// freiwillig abbricht (`rir > 0`), hat nichts "verfehlt".
    public static func missedMinimumAtFailure(_ set: ProgressionInputSet, lowerReps: Int) -> Bool {
        set.reps < lowerReps && set.rir <= 0
    }

    /// Das Gewicht NACH einem Abwaerts-Verdikt: eine Schrittweite weniger, nie unter eine Schrittweite.
    /// `nil` = es gibt nichts Niedrigeres (Gewicht <= Schrittweite, oder keine gueltige Schrittweite).
    /// Das Ergebnis liegt immer UNTER `base` - eine Reduktion darf nie erhoehen. Vorher rechnete der
    /// Applicator `max(Schritt, base - Schritt)` und machte so aus 2,0 kg bei Schrittweite 2,5 ein
    /// "Deload" auf 2,5 kg.
    public static func weightAfterDeload(from base: Double, step: Double) -> Double? {
        guard step > 0, base > step else { return nil }
        return max(base - step, step)
    }

    /// Basis fuer die naechste Vorgabe (Review TR3-01): das wirklich gehobene Gewicht. Der gespeicherte Vorschlag
    /// geht nur vor, solange eine Reduktion laeuft (Deload oder Rueckkehr nach einer Pause). Vorschlag 0 heisst
    /// "keiner" (im Editor getippt).
    public static func progressionBase(stored: Double?, lifted: Double?, reductionActive: Bool) -> Double? {
        let stored = stored.flatMap { $0 > 0 ? $0 : nil }
        let lifted = lifted.flatMap { $0 > 0 ? $0 : nil }
        return reductionActive ? stored ?? lifted : lifted ?? stored
    }

    /// Ein Erfolg senkt den Vorschlag nie. Liegt er schon ueber "gehoben + Schritt", wurde leichter trainiert als
    /// vorgeschlagen (etwa direkt nach der Deload-Woche, in der die Satzfelder noch das Deload-Gewicht tragen).
    /// Echt groesser: nach `apply` steht genau "gehoben + Schritt" da, und das Replay muss dasselbe sagen.
    public static func increaseWouldLower(stored: Double?, lifted: Double?, step: Double) -> Bool {
        guard let stored, let lifted, lifted > 0 else { return false }
        return stored > lifted + step
    }

    /// Das zuletzt gehobene Arbeitsgewicht: der schwerste Satz der juengsten Einheit, in der mit Gewicht trainiert
    /// wurde. `session` ist das Ende der Einheit.
    public static func latestLiftedWeight(_ logs: [(session: Date, weight: Double)]) -> Double? {
        let weighted = logs.filter { $0.weight > 0 }
        guard let latest = weighted.map(\.session).max() else { return nil }
        return weighted.filter { $0.session == latest }.map(\.weight).max()
    }

    /// Auswertung pro Uebung.
    ///
    /// - Parameter loggedSets: Tatsaechlich geloggte Saetze dieser Uebung in
    ///   der jetzt abgeschlossenen Session. Cardio- und Time-Based-Lifts
    ///   sollten gar nicht erst hier landen — das Filtern uebernimmt der
    ///   `ProgressionApplicator`.
    /// - Parameter targetRepsRange: `repsMin...repsMax` der Plan-Uebung.
    /// - Parameter targetSetCount: `Exercise.sets`. DEL-057: schuetzt vor
    ///   einem False-Positive, wenn der User Saetze geloescht/uebersprungen
    ///   hat. Nur wenn `loggedSets.count >= targetSetCount` darf Progression
    ///   triggern.
    /// - Parameter isCompound: True wenn Compound-Lift (Bankdruecken,
    ///   Kniebeuge, Kreuzheben, etc.). Default-RIR-Schwelle steigt → mehr
    ///   Reserve verlangt.
    /// - Parameter incrementStep: `progressionStep` der Plan-Uebung (kg).
    /// - Parameter targetRIROverride: Wenn vom User in den Plan-Settings
    ///   gesetzt, schlaegt sie jede andere Schwelle. Nil = Auto.
    /// - Parameter exerciseTargetRIR: Ziel-RIR der Plan-Uebung. Ohne Override ist
    ///   sie die Schwelle; nil = Compound-/Isolation-Standard (`requiredRIR`).
    public static func evaluate(
        loggedSets: [ProgressionInputSet],
        targetRepsRange: ClosedRange<Int>,
        targetSetCount: Int,
        isCompound: Bool,
        incrementStep: Double,
        targetRIROverride: Float? = nil,
        exerciseTargetRIR: Float? = nil
    ) -> ProgressionAction {
        // Ohne Daten kein Update — defensive Default, der User merkt's nicht.
        guard !loggedSets.isEmpty else { return .hold }

        let ordered = loggedSets.sorted { $0.setIndex < $1.setIndex }
        guard let lastSet = ordered.last else { return .hold }

        let upper = targetRepsRange.upperBound
        let lower = targetRepsRange.lowerBound

        // DEL-057 Bug-Fix #1: User darf keinen Satz unterschlagen. Wenn
        // weniger Saetze geloggt sind als der Plan vorsieht, koennen wir
        // keine Progression triggern — sonst genuegte ein einziger
        // Crash-Set bei Upper-Limit, um das Gewicht zu erhoehen.
        let hasEnoughSets = ordered.count >= targetSetCount

        // 1) Hat der User in JEDEM geloggten Satz die obere Rep-Grenze
        //    geknackt? `>=` statt `==`, weil manche User auch +1/+2
        //    schaffen wollen (z.B. AMRAP-Last-Set-Style).
        let allHitUpper = ordered.allSatisfy { $0.reps >= upper }

        // 2) DEL-057 Bug-Fix #2: Deload NUR wenn untere Grenze verfehlt
        //    UND User wirklich am Versagen war (`rir <= 0`). Wer den Satz
        //    freiwillig abbricht (rir > 0), bekommt nur `.hold` — wir
        //    nehmen ihm nicht das Gewicht weg, nur weil er heute keinen
        //    Bock hatte.
        let catastrophicFail = ordered.contains { missedMinimumAtFailure($0, lowerReps: lower) }

        // 3) DEL-057 Bug-Fix #3 (Flipped Operator): Form-war-sicher-Check
        //    ist jetzt `lastSet.rir >= requiredRIR`. Hohe Reserve =
        //    sicher zu erhoehen. Niedriges RIR (User ging zum Versagen)
        //    = naechstes Mal erstmal sauber durchziehen, BEVOR mehr drauf
        //    kommt.
        let threshold = requiredRIR(
            planOverride: targetRIROverride,
            exerciseTargetRIR: exerciseTargetRIR,
            isCompound: isCompound
        )
        let formWasSafe = lastSet.rir >= threshold

        if hasEnoughSets && allHitUpper && formWasSafe {
            return .increaseWeight(by: incrementStep)
        } else if catastrophicFail {
            return .deload(by: incrementStep)
        } else {
            return .hold
        }
    }
}

/// Pure-value-type-Projektion eines geloggten Satzes fuer den
/// `ProgressionEvaluator`. Nicht zu verwechseln mit `LiftAttempt` (das ist
/// die PR-Detection-Projektion ohne RIR). Mappen wir aus ExerciseLog
/// inkl. RIR + setIndex separat.
public struct ProgressionInputSet: Sendable, Hashable {
    public let setIndex: Int
    public let reps: Int
    public let rir: Float

    public init(setIndex: Int, reps: Int, rir: Float) {
        self.setIndex = setIndex
        self.reps = reps
        self.rir = rir
    }
}

/// Result eines Evaluator-Laufs fuer eine einzelne Uebung.
public enum ProgressionAction: Equatable, Sendable {
    /// Ziel erreicht — naechstes Workout +`step` kg auf suggestedWeight.
    case increaseWeight(by: Double)
    /// Mittelfeld — User soll's naechstes Mal sauberer schaffen, kein
    /// Gewichts-Wechsel.
    case hold
    /// Katastrophen-Fall — Gewicht war zu schwer, untere Rep-Grenze nicht
    /// erreicht. Empfehle, naechstes Mal `step` kg weniger zu probieren.
    case deload(by: Double)

    /// Convenience fuer UI-Render — wie viel das Gewicht sich aendert (+/-).
    /// Hold → 0.
    public var weightDelta: Double {
        switch self {
        case .increaseWeight(let by): return by
        case .deload(let by):         return -by
        case .hold:                   return 0
        }
    }
}

/// Erlaubte Inkrement-Stufen pro Uebung. UI-Picker mappt diese
/// auf das `progressionStep`-Double-Feld der Plan-Uebung.
public enum ProgressionStep: Double, CaseIterable, Sendable, Hashable {
    case quarter = 1.25   // Iso-Lifts mit Fractional-Plates
    case half    = 2.5    // Default fuer die meisten Uebungen
    case full    = 5.0    // Heavy Compounds (Kniebeuge / Kreuzheben)

    /// Best-fit Mapping zum eingespeicherten Double-Wert. Wenn der User
    /// per ExerciseEditor-Stepper eigene Werte eingibt (z.B. 1.0), kommt
    /// hier `.half` als sicherster Default — den User-Wert behaelt die
    /// Plan-Uebung selber, der enum dient nur dem Picker-UI.
    public init(closestTo raw: Double) {
        let allValues = Self.allCases
        let closest = allValues.min(by: { abs($0.rawValue - raw) < abs($1.rawValue - raw) })
        self = closest ?? .half
    }

    public var label: String {
        switch self {
        case .quarter: return "1,25 kg"
        case .half:    return "2,5 kg"
        case .full:    return "5 kg"
        }
    }
}
