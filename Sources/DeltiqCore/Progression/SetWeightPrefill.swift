import Foundation

/// Welches Gewicht im Satzfeld steht, wenn es einen frueheren Satz gibt (`SetRow.initializeOnce`).
public enum SetWeightPrefill {
    /// Der letzte Satz gewinnt - ausser der Plan liegt darunter (Absenz-Reduktion, Korrektur von Hand) oder seine
    /// Einheit begann vor dem letzten Deload-Ende. Dann stammt er womoeglich aus der Deload-Woche, und
    /// `endDeload` hat den Plan-Wert von davor zurueckgestellt. Es zaehlt der Beginn der Einheit: der Deload kann
    /// waehrend eines offenen Trainings enden, dessen Felder schon das Deload-Gewicht tragen.
    public static func weight(
        planned: Double?,
        lastWeight: Double,
        lastLoggedAt: Date,
        lastSessionStartedAt: Date?,
        deloadRestoredAt: Date?
    ) -> Double? {
        guard lastWeight > 0 else { return planned }
        guard let planned else { return lastWeight }
        let startedBeforeDeloadEnd = deloadRestoredAt.map { (lastSessionStartedAt ?? lastLoggedAt) < $0 } ?? false
        return planned < lastWeight || startedBeforeDeloadEnd ? planned : lastWeight
    }
}
