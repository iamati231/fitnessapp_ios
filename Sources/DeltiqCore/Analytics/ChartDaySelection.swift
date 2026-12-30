import Foundation

/// Auswahl in Charts mit mehreren Linien: Das Werte-Kaestchen nennt immer einen
/// echten Trainingstag und nur die Linien, die an diesem Tag einen Wert haben.
public enum ChartDaySelection {

    /// Der Datenpunkt im sichtbaren Bereich, der `target` am naechsten liegt.
    public static func nearestDate(to target: Date, in dates: [Date], within domain: ClosedRange<Date>) -> Date? {
        dates.filter { domain.contains($0) }
            .min { abs($0.timeIntervalSince(target)) < abs($1.timeIntervalSince(target)) }
    }

    /// Index des Werts am selben Kalendertag wie `day`; bei mehreren der
    /// zeitlich naechste.
    public static func index(onSameDayAs day: Date, in dates: [Date], calendar: Calendar = .current) -> Int? {
        dates.indices
            .filter { calendar.isDate(dates[$0], inSameDayAs: day) }
            .min { abs(dates[$0].timeIntervalSince(day)) < abs(dates[$1].timeIntervalSince(day)) }
    }

    /// Abstand eines Tipps zur Mitte der Woche, die bei `weekStart` beginnt. Mit
    /// `unit: .weekOfYear` steht ein Wochenpunkt dort, nicht an seinem Anfang.
    public static func distanceToMidWeek(from weekStart: Date, to target: Date) -> TimeInterval {
        abs(weekStart.timeIntervalSince(target) + 3.5 * 86_400)
    }
}
