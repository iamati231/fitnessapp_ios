import Foundation

public enum ChartDomainStart {
    /// Linke Kante fuer den Zeitraum „Max“. Umfassen die Daten keine Woche
    /// (z.B. nur die erste Einheit von heute), zeigt das Diagramm einen Monat;
    /// sonst klebt der Punkt am Rand und jede Achsenbeschriftung nennt denselben Tag.
    public static func allData(oldest: Date, now: Date, calendar: Calendar = .current) -> Date {
        guard now.timeIntervalSince(oldest) < 7 * 86_400 else { return oldest }
        return calendar.date(byAdding: .month, value: -1, to: now) ?? oldest
    }
}
