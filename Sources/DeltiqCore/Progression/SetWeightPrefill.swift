import Foundation

/// Welches Gewicht im Satzfeld steht, wenn es einen frueheren Satz gibt (`SetRow.initializeOnce`).
public enum SetWeightPrefill {
    /// Der letzte Satz gewinnt - ausser der Plan liegt darunter (Absenz-Reduktion, Korrektur von Hand) oder der
    /// Satz ist aelter als das letzte Deload-Ende. Dann stammt er womoeglich aus der Deload-Woche, und
    /// `endDeload` hat den Plan-Wert von davor zurueckgestellt.
    public static func weight(
        planned: Double?,
        lastWeight: Double,
        lastLoggedAt: Date,
        deloadRestoredAt: Date?
    ) -> Double? {
        guard lastWeight > 0 else { return planned }
        guard let planned else { return lastWeight }
        let loggedBeforeDeloadEnd = deloadRestoredAt.map { lastLoggedAt < $0 } ?? false
        return planned < lastWeight || loggedBeforeDeloadEnd ? planned : lastWeight
    }
}
