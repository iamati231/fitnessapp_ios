#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import Foundation
import DeltiqCore

extension MealPlanWarning {

    /// Der Hinweis in der Sprache der App (Review AN1-14).
    var localizedText: String {
        switch self {
        case .onlyOneRecipe(let mealType):
            return String(format: String(localized: "mealPlanner.warning.onlyOneRecipe", bundle: .module),
                          String(localized: String.LocalizationValue(mealType.localizationKey), bundle: .module))
        case .catalogMissing:
            return String(localized: "mealPlanner.warning.catalogMissing", bundle: .module)
        case .nutrientsIncomplete:
            return String(localized: "mealPlanner.warning.nutrientsIncomplete", bundle: .module)
        case .scalingImpossible:
            return String(localized: "mealPlanner.warning.scalingImpossible", bundle: .module)
        case .partialOptimization:
            return String(localized: "mealPlanner.warning.partialOptimization", bundle: .module)
        case .goalConflict(let low, let high, let followsCalories):
            let format = followsCalories
                ? String(localized: "mealPlanner.warning.goalConflictCalories", bundle: .module)
                : String(localized: "mealPlanner.warning.goalConflictMacros", bundle: .module)
            return String(format: format, Self.factorText(low), Self.factorText(high))
        }
    }

    private static func factorText(_ factor: Double) -> String {
        factor.formatted(.number.precision(.fractionLength(1)))
    }
}
#endif
