import Foundation

/// Aktivitätslevel für den Tagesverbrauch (Grundumsatz × Faktor).
public enum ActivityLevel: String, CaseIterable, Sendable {
    case sedentary  = "sedentary"
    case light      = "light"
    case moderate   = "moderate"
    case active     = "active"
    case veryActive = "very_active"

    /// Physical Activity Level multipliers — the standard Harris/Mifflin scale.
    public var factor: Double {
        switch self {
        case .sedentary:  return 1.2
        case .light:      return 1.375
        case .moderate:   return 1.55
        case .active:     return 1.725
        case .veryActive: return 1.9
        }
    }

    /// Die eigene Wahl gilt immer. Ohne sie zählt der Vorschlag, sonst „Moderat“.
    public static func effective(saved: String, suggestion: ActivitySuggestion?) -> ActivityLevel {
        ActivityLevel(rawValue: saved) ?? suggestion?.level ?? .moderate
    }
}

/// Vorschlag für das Aktivitätslevel aus Schritten und geloggten Trainings.
public struct ActivitySuggestion: Equatable, Sendable {
    public static let windowDays = 28

    public let level: ActivityLevel
    /// Ø Schritte an Tagen mit Messung; `nil` bei weniger als 7 solchen Tagen.
    public let averageSteps: Double?
    /// `nil` bei weniger als einem Trainingstag pro Woche.
    public let trainingDaysPerWeek: Double?

    /// Das höhere der beiden Signale gilt: Ein Lauf zählt bei Schritten und
    /// Trainings, addiert wäre er doppelt. Fehlende Daten sind keine Ruhe.
    public static func from(
        dailySteps: [Double],
        trainingDates: [Date],
        now: Date,
        calendar: Calendar
    ) -> ActivitySuggestion? {
        let stepDays = dailySteps.filter { $0 > 0 }
        let averageSteps = stepDays.count >= 7 ? stepDays.reduce(0, +) / Double(stepDays.count) : nil
        let perWeek = trainingDaysPerWeek(trainingDates, now: now, calendar: calendar)

        let signals = [averageSteps.map(level(forSteps:)), perWeek.map(level(forTrainingDays:))]
        guard let level = signals.compactMap({ $0 }).max(by: { $0.factor < $1.factor }) else {
            return nil
        }
        return ActivitySuggestion(level: level, averageSteps: averageSteps, trainingDaysPerWeek: perWeek)
    }

    /// Schrittklassen nach Tudor-Locke und Bassett.
    private static func level(forSteps steps: Double) -> ActivityLevel {
        switch steps {
        case ..<5_000:  return .sedentary
        case ..<7_500:  return .light
        case ..<10_000: return .moderate
        case ..<12_500: return .active
        default:        return .veryActive
        }
    }

    /// Wie die Beschreibungen in der Auswahl: 1–2 leicht, 3–5 moderat, 6–7 aktiv.
    private static func level(forTrainingDays perWeek: Double) -> ActivityLevel {
        perWeek >= 6 ? .active : perWeek >= 3 ? .moderate : .light
    }

    private static func trainingDaysPerWeek(_ dates: [Date], now: Date, calendar: Calendar) -> Double? {
        let today = calendar.startOfDay(for: now)
        let days = Set(dates.map { calendar.startOfDay(for: $0) }).filter { $0 <= today }
        guard let first = days.min(),
              let windowStart = calendar.date(byAdding: .day, value: 1 - windowDays, to: today),
              let sinceFirst = calendar.dateComponents([.day], from: first, to: today).day
        else { return nil }
        // Wer neu ist, wird an den bisherigen Wochen gemessen, mindestens an zwei.
        let observedDays = min(max(sinceFirst + 1, 14), windowDays)
        let perWeek = Double(days.filter { $0 >= windowStart }.count) * 7 / Double(observedDays)
        return perWeek >= 1 ? perWeek : nil
    }
}
