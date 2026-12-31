import Foundation

/// Hinweise aus Generator und Optimierer. Sie werden als stabile Codes gespeichert und erst in der Oberflaeche
/// uebersetzt (Review AN1-14).
public enum MealPlanWarning: Equatable, Sendable {
    case onlyOneRecipe(MealType)
    case catalogMissing
    /// Portionen nur ungefaehr angepasst, weil Naehrwerte fehlen.
    case nutrientsIncomplete
    case scalingImpossible
    case partialOptimization
    /// `followsCalories`: Die Portionen richten sich nach dem Kalorienziel.
    case goalConflict(min: Double, max: Double, followsCalories: Bool)

    private static let separator = " | "

    public var code: String {
        switch self {
        case .onlyOneRecipe(let mealType): return "onlyOneRecipe:\(mealType.rawValue)"
        case .catalogMissing: return "catalogMissing"
        case .nutrientsIncomplete: return "nutrientsIncomplete"
        case .scalingImpossible: return "scalingImpossible"
        case .partialOptimization: return "partialOptimization"
        case .goalConflict(let low, let high, let followsCalories):
            return "goalConflict:\(low):\(high):\(followsCalories ? 1 : 0)"
        }
    }

    public init?(code: String) {
        let parts = code.split(separator: ":").map(String.init)
        switch (parts.first, parts.count) {
        case ("onlyOneRecipe", 2):
            guard let mealType = MealType(rawValue: parts[1]) else { return nil }
            self = .onlyOneRecipe(mealType)
        case ("catalogMissing", 1): self = .catalogMissing
        case ("nutrientsIncomplete", 1): self = .nutrientsIncomplete
        case ("scalingImpossible", 1): self = .scalingImpossible
        case ("partialOptimization", 1): self = .partialOptimization
        case ("goalConflict", 4):
            guard let low = Double(parts[1]), let high = Double(parts[2]) else { return nil }
            self = .goalConflict(min: low, max: high, followsCalories: parts[3] == "1")
        default: return nil
        }
    }

    /// Alle Hinweise eines gespeicherten Textes. Fremde Teile, etwa die frueheren deutschen Freitexte, fallen weg.
    public static func list(from text: String?) -> [MealPlanWarning] {
        (text ?? "").components(separatedBy: separator).compactMap { MealPlanWarning(code: $0) }
    }

    /// Der zu speichernde Text; `nil` ohne Hinweise.
    public static func text(_ warnings: [MealPlanWarning]) -> String? {
        warnings.isEmpty ? nil : warnings.map(\.code).joined(separator: separator)
    }
}
