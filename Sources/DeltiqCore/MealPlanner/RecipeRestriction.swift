import Foundation

/// Warum ein Rezept nicht zu den Ernährungsfiltern passt. Die Rezeptauswahl und die
/// Prüfung schon geplanter Rezepte nutzen dieselben Regeln.
public enum RecipeRestriction: Equatable, Sendable {
    case excludedRecipe
    case dietaryStyle(DietaryStyle)
    case halal
    case allergen(RecipeAllergen)
    case allergensUnverified
}

extension UserNutritionPreferences {
    /// Alle verletzten Filter in fester Reihenfolge; leer heißt: das Rezept passt.
    public func restrictions(violatedBy recipe: Recipe) -> [RecipeRestriction] {
        var result: [RecipeRestriction] = []
        if excludedRecipeIDs.contains(recipe.id) {
            result.append(.excludedRecipe)
        }
        if !MealPlanGenerator.matchesDietaryStyle(recipe, style: dietaryStyle) {
            result.append(.dietaryStyle(dietaryStyle))
        }
        if requiresHalal,
           recipe.dietaryTags.contains(.containsPork) || recipe.dietaryTags.contains(.containsAlcohol) {
            result.append(.halal)
        }
        if hasAllergenFilter {
            // allergenVerified=false heißt unbekannt und zählt bei jedem Ausschluss als Verstoß.
            if recipe.allergenVerified {
                result += allergenExclusions
                    .filter { recipe.allergens.contains($0) }
                    .sorted { $0.rawValue < $1.rawValue }
                    .map { RecipeRestriction.allergen($0) }
            } else {
                result.append(.allergensUnverified)
            }
        }
        return result
    }
}
