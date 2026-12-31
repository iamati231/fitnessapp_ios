import Foundation

/// Dauer und Systemlast von Cardio fuer die Tagesanalyse (Review GE2-05/GE2-06).
public enum CardioEstimate {
    private static let maxSeconds = 24 * 3_600

    /// Dauer EINES Satzes in Sekunden. `isEstimated`: die Dauer stand nicht fest, sondern kommt aus einem Richttempo
    /// oder dem Standardwert. Ohne Dauer und Strecke gelten 20 Minuten fuer die ganze Uebung, nicht je Satz.
    public static func secondsPerSet(
        sets: Int, durationMinutes: Int?, distanceKm: Double?, paceMinutesPerKm: Double?, sport: TrainingTypeKind?
    ) -> (seconds: Int, isEstimated: Bool) {
        if let durationMinutes, durationMinutes > 0 {
            return (min(durationMinutes, maxSeconds / 60) * 60, false)
        }
        if let distanceKm, distanceKm > 0 {
            if let paceMinutesPerKm, paceMinutesPerKm > 0 {
                return (clamped(distanceKm * paceMinutesPerKm * 60), false)
            }
            let referencePace: Double = sport == .cycling ? 2.5 : 6
            return (clamped(distanceKm * referencePace * 60), true)
        }
        return (1_200 / max(sets, 1), true)
    }

    /// Anteil eines Cardio-Satzes an der Systemlast (Skala von `DayAnalyzer`): ein halber Punkt je Minute.
    public static func systemicPoints(seconds: Int) -> Double {
        Double(seconds) / 60 * 0.5
    }

    private static func clamped(_ seconds: Double) -> Int {
        seconds < Double(maxSeconds) ? Int(seconds.rounded()) : maxSeconds
    }
}
