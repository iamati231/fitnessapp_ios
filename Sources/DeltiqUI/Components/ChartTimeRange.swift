#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import Charts
import DeltiqCore

/// Zeitbereichs-Filter fuer die Dashboard-Trend-Charts
/// (Compound-Lift-Trend + Cardio-Pace-Trend).
///
/// Bei langfristiger Nutzung wird die X-Achse mit allen historischen Punkten
/// gedraengt. Dieser Filter klemmt die sichtbare Domain auf 1 / 3 Monate
/// (oder `max` = alle Daten) und sorgt fuer lesbare Achsen-Labels.
///
/// `String`-RawValue, damit `@AppStorage` den gewaehlten Bereich direkt
/// persistieren kann (RawRepresentable-Support, RawValue == String).
enum ChartTimeRange: String, CaseIterable, Identifiable, Sendable {
    case oneMonth
    case threeMonths
    case max

    var id: String { rawValue }

    /// Kompaktes Label fuer den Segmented-Picker ("1M" / "3M" / "Max").
    var label: String {
        switch self {
        case .oneMonth:    return String(localized: "chart.timeRange.oneMonth", bundle: .module)
        case .threeMonths: return String(localized: "chart.timeRange.threeMonths", bundle: .module)
        case .max:         return String(localized: "chart.timeRange.max", bundle: .module)
        }
    }

    /// Anzahl Monate zurueck ab `now`. `nil` fuer `.max` (linke Kante kommt
    /// dort vom aeltesten Datenpunkt).
    private var monthsBack: Int? {
        switch self {
        case .oneMonth:    return 1
        case .threeMonths: return 3
        case .max:         return nil
        }
    }

    /// Cutoff fuer die Punkt-Filterung — die Monats-Grenze (heute minus N
    /// Monate). `nil` = kein Filter (`.max` zeigt alle Punkte).
    func cutoff(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let monthsBack else { return nil }
        return calendar.date(byAdding: .month, value: -monthsBack, to: now)
    }

    /// Harte X-Achsen-Domain — IMMER gesetzt (auch fuer `.max`),
    /// rechtes Ende IMMER `now` (heute), damit das Fortschritts-Chart nicht
    /// am letzten Datenpunkt endet, sondern am aktuellen Datum. Kein Padding
    /// mehr — die linke Kante ist exakt:
    ///   * `.oneMonth`    → heute − 1 Monat
    ///   * `.threeMonths` → heute − 3 Monate
    ///   * `.max`         → aeltester Datenpunkt (oder 6-Monats-Fallback,
    ///     wenn keine Daten). Bei degeneriertem Bereich (lower >= upper)
    ///     faellt es auf heute − 1 Monat zurueck, damit der Chart Breite hat.
    func domain(now: Date = Date(),
                oldestDataDate: Date? = nil,
                calendar: Calendar = .current) -> ClosedRange<Date> {
        let upper = now
        let rawLower: Date
        switch self {
        case .oneMonth, .threeMonths:
            rawLower = cutoff(now: now, calendar: calendar) ?? now
        case .max:
            let fallback = calendar.date(byAdding: .month, value: -6, to: now) ?? now
            rawLower = oldestDataDate.map {
                ChartDomainStart.allData(oldest: $0, now: now, calendar: calendar)
            } ?? fallback
        }
        // Degeneriert (leerer Bereich) → Mindestbreite 1 Monat.
        guard rawLower < upper else {
            let safe = calendar.date(byAdding: .month, value: -1, to: upper) ?? upper.addingTimeInterval(-86_400)
            return safe...upper
        }
        return rawLower...upper
    }

    /// Feste, kalender-verankerte Tick-Daten fuer die X-Achsen-Labels —
    /// UNABHAENGIG von den vorliegenden Trainings-Datenpunkten, damit die
    /// Labels nicht je nach Datenlage hin- und herspringen.
    ///
    ///   * `.oneMonth`   → 1. + 15. jedes Monats im Fenster (heute−1M … heute).
    ///   * `.threeMonths`→ 1. jedes Monats (3-4 Labels).
    ///   * `.max`        → `nil` → `.automatic(desiredCount:)` (Spannweite
    ///     variabel, fixe Kalender-Anker waeren ggf. zu dicht/zu spaerlich).
    func axisDates(now: Date = Date(), calendar: Calendar = .current, oldestDataDate: Date? = nil) -> [Date]? {
        let daysOfMonth: [Int]
        let rangeStart: Date
        switch self {
        case .oneMonth:
            guard let c = cutoff(now: now, calendar: calendar) else { return nil }
            daysOfMonth = [1, 15]
            rangeStart = c
        case .threeMonths:
            guard let c = cutoff(now: now, calendar: calendar) else { return nil }
            daysOfMonth = [1]
            rangeStart = c
        case .max:
            // Spannweite variabel (Monate bis Jahre) - ein fester Tick pro
            // Monat waere bei langer Historie zu dicht (Labels ueberlappen/
            // werden abgeschnitten, Bug-Report). .automatic(desiredCount:)
            // im Aufrufer passt sich stattdessen an die echte Chart-Breite an.
            return nil
        }
        return Self.calendarTicks(
            daysOfMonth: daysOfMonth,
            within: rangeStart...now,
            calendar: calendar
        )
    }

    /// Erzeugt Kalender-Anker (bestimmte Tage im Monat) innerhalb eines
    /// Datums-Fensters. Iteriert Monat fuer Monat ueber das Fenster und baut
    /// die Tage via `DateComponents` (robuster als `date(bySetting:)`).
    private static func calendarTicks(
        daysOfMonth: [Int],
        within window: ClosedRange<Date>,
        calendar: Calendar
    ) -> [Date] {
        var result: [Date] = []
        // Beim 1. des Monats der unteren Fenster-Grenze starten.
        guard var cursor = calendar.date(
            from: calendar.dateComponents([.year, .month], from: window.lowerBound)
        ) else { return [] }

        while cursor <= window.upperBound {
            let comps = calendar.dateComponents([.year, .month], from: cursor)
            for day in daysOfMonth {
                var dc = DateComponents()
                dc.year = comps.year
                dc.month = comps.month
                dc.day = day
                if let tick = calendar.date(from: dc),
                   window.contains(tick) {
                    result.append(tick)
                }
            }
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}

// MARK: - Picker-Component

@available(iOS 17.0, macOS 14.0, *)
struct ChartTimeRangePicker: View {
    @Binding var selection: ChartTimeRange

    var body: some View {
        DeltiqSegmentedPicker(
            options: ChartTimeRange.allCases.map { DeltiqSegmentedOption($0, label: $0.label) },
            selection: $selection
        )
    }
}

#endif
