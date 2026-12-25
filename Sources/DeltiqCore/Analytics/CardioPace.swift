import Foundation

/// Strecke und Zeit fuer eine Lauf-Pace. Beides stammt immer aus denselben
/// Saetzen, und das Gehen zum Auf- und Auslaufen bleibt aussen vor: sonst
/// zieht seine Zeit die Pace nach unten.
public enum CardioPace {
    public struct Sample: Sendable, Equatable {
        public let exerciseName: String?
        public let distanceKm: Double?
        public let durationSeconds: Int?

        public init(exerciseName: String?, distanceKm: Double?, durationSeconds: Int?) {
            self.exerciseName = exerciseName
            self.distanceKm = distanceKm
            self.durationSeconds = durationSeconds
        }
    }

    /// `keepWalkingOnlySessions`: gibt es nur beim Gehen Strecke UND Zeit, zaehlt
    /// die Geh-Pace (Anzeige je Einheit); fuer den Lauf-Fortschritt nicht.
    /// `nil`, wenn kein Satz Strecke und Zeit traegt.
    public static func totals(
        _ samples: [Sample], keepWalkingOnlySessions: Bool
    ) -> (distanceKm: Double, durationSeconds: Int)? {
        let paired = samples.compactMap { sample -> (walking: Bool, km: Double, seconds: Int)? in
            guard let km = sample.distanceKm, km > 0,
                  let seconds = sample.durationSeconds, seconds > 0 else { return nil }
            let walking = sample.exerciseName.map(HealthWorkoutPlanner.isWalking(exerciseName:)) ?? false
            return (walking, km, seconds)
        }
        var relevant = paired.filter { !$0.walking }
        if relevant.isEmpty && keepWalkingOnlySessions { relevant = paired }
        guard !relevant.isEmpty else { return nil }
        return (relevant.reduce(0) { $0 + $1.km }, relevant.reduce(0) { $0 + $1.seconds })
    }
}
