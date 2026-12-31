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

    /// Zeitpunkt fuer eine Mahlzeit aus dem Plan, der nur den Tag kennt: heute die jetzige Uhrzeit, sonst eine
    /// uebliche im Fenster von `MealType.suggested`.
    public static func planMoment(on day: Date, mealType: MealType, now: Date, calendar: Calendar = .current) -> Date {
        if calendar.isDate(day, inSameDayAs: now) { return moment(on: day, at: now, calendar: calendar) }
        let hour: Int
        switch mealType {
        case .breakfast: hour = 8
        case .lunch: hour = 12
        case .snack: hour = 16
        case .dinner: hour = 19
        }
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }
}
