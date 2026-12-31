import Foundation

/// Satzzeilen einer Uebung im Training: was beim Oeffnen drinsteht (`SetRow`), wie sie nummeriert sind und wie viele
/// es sein muessen (`ExerciseCard`, `ActiveWorkoutView`).
public enum SetSlots {
    /// Ein geloggter Satz, so weit die Vorbelegung ihn braucht.
    public struct Logged: Sendable {
        let weight: Double
        let reps: Int
        let rir: Float
        let date: Date
        let sessionStartedAt: Date?

        public init(weight: Double, reps: Int, rir: Float, date: Date, sessionStartedAt: Date?) {
            self.weight = weight
            self.reps = reps
            self.rir = rir
            self.date = date
            self.sessionStartedAt = sessionStartedAt
        }
    }

    public struct Values: Equatable, Sendable {
        public let weight: Double?
        public let reps: Int
        public let rir: Float

        public init(weight: Double?, reps: Int, rir: Float) {
            self.weight = weight
            self.reps = reps
            self.rir = rir
        }
    }

    /// Reihenfolge: der eigene Eintrag der Zeile, der Satz direkt darueber in DIESEM Training, derselbe Satz aus einem
    /// frueheren Training, sonst der Plan.
    public static func prefill(
        existing: Logged?,
        above: Logged?,
        previous: Logged?,
        planned: Double?,
        repsMin: Int,
        repsMax: Int,
        targetRir: Float,
        deloadRestoredAt: Date?
    ) -> Values {
        // Aus diesem Training: wie geloggt. Ohne Gewicht heisst ohne - der Vorschlag saehe aus wie der gespeicherte
        // Wert und wuerde beim naechsten Haken mitgeschrieben.
        if let log = existing ?? above {
            return Values(weight: log.weight > 0 ? log.weight : nil, reps: log.reps, rir: log.rir)
        }
        if let previous {
            let weight = SetWeightPrefill.weight(planned: planned, lastWeight: previous.weight,
                                                 lastLoggedAt: previous.date,
                                                 lastSessionStartedAt: previous.sessionStartedAt,
                                                 deloadRestoredAt: deloadRestoredAt)
            return Values(weight: weight, reps: previous.reps, rir: previous.rir)
        }
        return Values(weight: planned, reps: (repsMin + repsMax) / 2, rir: targetRir)
    }

    /// Neue Satznummer eines Eintrags, wenn der Satz `removed` entfaellt: die dahinter ruecken auf.
    public static func index(_ index: Int, afterRemoving removed: Int) -> Int {
        index > removed ? index - 1 : index
    }

    /// `count`, aber mindestens so viele, dass kein geloggter Satz unsichtbar weiterzaehlt.
    public static func count(_ count: Int, covering loggedIndices: [Int]) -> Int {
        max(count, (loggedIndices.max() ?? -1) + 1)
    }
}
