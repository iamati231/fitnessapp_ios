// Bewusste Designentscheidungen:
//   - Cardio-/Time-based Logs werden ausgeklammert (kein Volume-Begriff).
//   - Eine Woche wird durch `Calendar.dateInterval(of: .weekOfYear, ...)`
//     definiert — respektiert das User-Locale (Mo-Start in DE, So-Start
//     in US). Caller muss `Calendar.current` reichen.
//   - Wochen ohne Strength-Aktivität bekommen einen Eintrag mit
//     `volumeKg == 0`. Das macht das Chart-Rendering ehrlicher (Lücken
//     sind sichtbar als 0er-Bars statt Phantom-Verbindungs-Linien) und
//     lässt sich auf der View-Seite trivial herausfiltern, falls man
//     "nur trainierte Wochen" zeigen will.

import Foundation

public struct VolumeWeekPoint: Identifiable, Equatable, Sendable {
    public let weekStart: Date        // Mo (DE) bzw. So (US) 00:00 lokal
    public let volumeKg: Double

    public var id: Date { weekStart }

    public init(weekStart: Date, volumeKg: Double) {
        self.weekStart = weekStart
        self.volumeKg = volumeKg
    }
}

public enum VolumeOverTimeAggregator {

    /// Aggregiert die Logs in Wochen-Bukets innerhalb von `windowStart...now`.
    /// Liefert ein lückenloses Array — jede Woche im Fenster bekommt einen
    /// Eintrag, auch wenn `volumeKg == 0`.
    ///
    /// - Parameter logs: pro Log ein Tuple. `isCardio`/`isTimeBased` true →
    ///   wird übersprungen (kein Volume-Begriff).
    /// - Parameter windowStart: linke Kante des Charts. Die erste Woche zaehlt
    ///   ganz, auch wenn `windowStart` mitten in ihr liegt - sonst sieht ihr
    ///   Balken wie ein Einbruch aus (Review AN2-02).
    /// - Parameter now: rechte Kante (default `Date()`).
    /// - Parameter calendar: Locale-Sensible Wochengrenze.
    public static func aggregate(
        logs: [(date: Date, weightKg: Double, reps: Int, isCardio: Bool, isTimeBased: Bool)],
        windowStart: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [VolumeWeekPoint] {
        let firstWeek = weekStartFor(windowStart, calendar: calendar)
        var bucketTotals: [Date: Double] = [:]
        for log in logs {
            guard !log.isCardio, !log.isTimeBased else { continue }
            guard log.date >= firstWeek, log.date <= now else { continue }
            let weekStart = weekStartFor(log.date, calendar: calendar)
            let setVolume = log.weightKg * Double(log.reps)
            bucketTotals[weekStart, default: 0] += setVolume
        }

        var result: [VolumeWeekPoint] = []
        var cursor = firstWeek
        let upper = weekStartFor(now, calendar: calendar)
        // Hang-Fix: ein korrupter/absurd alter `windowStart` (z.B. ein Epoch-
        // oder distantPast-Datum beim Aufrufer) schickt diese Schleife in
        // Millionen Iterationen und haengt den Hauptthread dauerhaft. Deckel
        // bei 1560 Wochen (30 Jahre) - weit mehr als jede reale
        // Trainingshistorie, aber endlich. Behalten werden die NEUESTEN Wochen
        // (Review AN2-09).
        if let earliest = calendar.date(byAdding: .weekOfYear, value: -(Self.maxWeeksInWindow - 1), to: upper),
           cursor < earliest {
            cursor = weekStartFor(earliest, calendar: calendar)
        }
        var weeksEmitted = 0
        while cursor <= upper, weeksEmitted < Self.maxWeeksInWindow {
            let volume = bucketTotals[cursor] ?? 0
            result.append(VolumeWeekPoint(weekStart: cursor, volumeKg: volume))
            weeksEmitted += 1
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    /// Safety cap for the weekly-bucketing loop in `aggregate` - see the
    /// hang-fix comment there.
    private static let maxWeeksInWindow = 1560

    /// Wochenbeginn fuer einen beliebigen Tag — `Calendar.dateInterval(of:
    /// .weekOfYear)` ist das robusteste Mittel; Locale-Sensitivity ist eingebaut.
    private static func weekStartFor(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }
}
