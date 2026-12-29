import Foundation

/// Vorschlag aus Zielgewicht und letzter Messung: abnehmen, zunehmen oder nichts.
public enum GoalWeightDirection: Equatable, Sendable {
    case lose
    case gain

    /// Naeher als so viele Kilo am Ziel gilt als erreicht.
    private static let toleranceKg = 0.5

    /// `nil`, wenn Angaben fehlen, das Ziel erreicht ist oder Abnehmen ins
    /// Untergewicht (BMI unter 18,5) fuehren wuerde.
    public static func towards(goalKg: Double?, currentKg: Double?, heightCm: Double) -> GoalWeightDirection? {
        guard let goalKg, let currentKg, goalKg > 0, currentKg > 0,
              abs(goalKg - currentKg) > toleranceKg else { return nil }
        if goalKg > currentKg { return .gain }
        if heightCm > 0, BodyCalculations.bmi(weightKg: goalKg, heightCm: heightCm) < 18.5 { return nil }
        return .lose
    }
}

/// Faustregel fuer das Tempo: rund 7700 kcal entsprechen einem Kilo Koerpergewicht.
public enum GoalWeightPace {
    private static let kcalPerKg = 7700.0

    public static func kgPerWeek(dailyKcalAdjustment: Int) -> Double {
        Double(abs(dailyKcalAdjustment)) * 7 / kcalPerKg
    }

    /// Angebrochene Wochen zaehlen ganz; `nil` ohne Ueberschuss oder Defizit.
    public static func weeks(fromKg: Double, toKg: Double, dailyKcalAdjustment: Int) -> Int? {
        guard dailyKcalAdjustment != 0 else { return nil }
        let weeks = abs(toKg - fromKg) * kcalPerKg / Double(abs(dailyKcalAdjustment) * 7)
        // Der Abzug faengt Rundungsreste ab (64,4 - 61,4 ist nicht genau 3).
        return Int((weeks - 1e-9).rounded(.up))
    }
}
