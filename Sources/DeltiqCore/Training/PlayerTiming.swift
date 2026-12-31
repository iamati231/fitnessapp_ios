import Foundation

/// Die Zeitregeln der Zeit-Trainings an einer Stelle, mit festen Zeitpunkten pruefbar (Review TR1-10).
public enum PlayerTiming {
    /// So spaet nach dem Ende wird ein Ton oder ein Vibrieren noch ausgegeben (Review TR1-06).
    public static let lateSignalSeconds = 2
    /// So lange haelt eine Pause das stille Audio am Laufen (Review TR1-09).
    public static let maxPausedAudioSeconds: TimeInterval = 15 * 60

    public static func isSignalDue(overshootSeconds: Int) -> Bool {
        overshootSeconds <= lateSignalSeconds
    }

    /// Auch `true`, wenn `end` noch bevorsteht (vorzeitig beendet).
    public static func isSignalDue(end: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(end) <= TimeInterval(lateSignalSeconds)
    }

    public static func pausedAudioSecondsLeft(pausedSince: Date, now: Date = Date()) -> TimeInterval {
        max(0, maxPausedAudioSeconds - now.timeIntervalSince(pausedSince))
    }

    /// Ende eines Laufs: nach `activeLimit` Trainingssekunden plus Pausen, nicht erst beim Tipp auf
    /// "Speichern" (Review TR1-02). `nil` = der Lauf hat kein festes Ende.
    public static func runEnd(start: Date, pausedSeconds: TimeInterval, activeLimit: Int?, now: Date = Date()) -> Date {
        guard let activeLimit else { return now }
        return min(now, start.addingTimeInterval(pausedSeconds + TimeInterval(activeLimit)))
    }

    /// `activeLimit` aus den gespeicherten Feldern, fuer den Abschluss ausserhalb des Players. Die
    /// Ersatzwerte entsprechen denen der Player.
    public static func activeLimitSeconds(format: WorkoutTimeFormat?, capMinutes: Int?, finishTimeSeconds: Int?) -> Int? {
        switch format {
        case .amrap: return max(1, capMinutes ?? 15) * 60
        case .emom: return max(1, capMinutes ?? 12) * 60
        case .forTime: return finishTimeSeconds ?? capMinutes.map { $0 * 60 }
        case .circuit, .enduranceIntervals, nil: return nil
        }
    }

    /// Welche EMOM-Minuten beim Erreichen des Deckels zaehlen (Review TR1-03). `nil`: der Player hat den
    /// Lauf bis zum Ende begleitet, alle zaehlen. Sonst lief die Zeit ohne ihn ab, und es zaehlen nur die
    /// angetippten und die, die er bis dahin gesehen hat.
    public static func emomCreditedMinutes(
        totalMinutes: Int, tapped: Set<Int>, minutesSeenBeforeReopening: Int?
    ) -> Set<Int> {
        let all = 1...max(1, totalMinutes)
        guard let seen = minutesSeenBeforeReopening else { return Set(all) }
        return tapped.union(all.prefix(max(0, seen))).filter { all.contains($0) }
    }
}
