import Foundation

/// Welcher Tag auf dem Ernaehrungs-Tab steht und mit welcher Uhrzeit dort gebucht wird (Review AN1-01).
public enum SelectedDay {

    /// Stand die Auswahl auf dem damaligen Heute, geht sie mit dem Tageswechsel mit. Ein bewusst gewaehlter anderer Tag
    /// bleibt.
    public static func followingToday(
        _ selected: Date, lastSeen: Date, now: Date, calendar: Calendar = .current
    ) -> Date {
        let dayChanged = !calendar.isDate(lastSeen, inSameDayAs: now)
        return dayChanged && calendar.isDate(selected, inSameDayAs: lastSeen) ? now : selected
    }

    /// Der gewaehlte Tag mit der jetzigen Uhrzeit - sonst bliebe die Uhrzeit stehen, zu der der Tag gewaehlt wurde.
    public static func moment(on day: Date, at now: Date, calendar: Calendar = .current) -> Date {
        var parts = calendar.dateComponents([.era, .year, .month, .day], from: day)
        let time = calendar.dateComponents([.hour, .minute, .second], from: now)
        parts.hour = time.hour
        parts.minute = time.minute
        parts.second = time.second
        return calendar.date(from: parts) ?? day
    }
}
