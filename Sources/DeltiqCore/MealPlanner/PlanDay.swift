import Foundation

/// Kalendertag eines gespeicherten Essensplans. Gespeichert ist der Tagesbeginn der
/// Zeitzone, in der der Plan angelegt wurde.
public enum PlanDay {

    /// Der Tag als jjjjmmtt, gesehen aus `timeZone`.
    public static func key(_ stored: Date, timeZone: TimeZone = .current) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var instant = stored
        if calendar.startOfDay(for: stored) != stored {
            // Anderswo angelegt: Ein Tagesbeginn liegt 13 h vor bis 11 h nach der
            // UTC-Mitternacht seines Tages (Zeitzonen UTC+13 bis UTC-11).
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            instant = stored.addingTimeInterval(13 * 3600)
        }
        let day = calendar.dateComponents([.year, .month, .day], from: instant)
        return day.year! * 10_000 + day.month! * 100 + day.day!
    }

    /// Der Plan fuer den Tag von `day`. Gibt es zwei, gewinnt der mit Mahlzeiten,
    /// davon der hier angelegte.
    public static func plan<Plan>(
        on day: Date, in plans: [Plan], timeZone: TimeZone = .current,
        date: (Plan) -> Date, isEmpty: (Plan) -> Bool
    ) -> Plan? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: day)
        let wanted = key(start, timeZone: timeZone)

        let matches = plans.filter { key(date($0), timeZone: timeZone) == wanted }
        let filled = matches.filter { !isEmpty($0) }
        let candidates = filled.isEmpty ? matches : filled
        return candidates.first { date($0) == start } ?? candidates.first
    }
}
