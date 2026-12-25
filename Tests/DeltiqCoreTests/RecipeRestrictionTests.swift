import XCTest
@testable import DeltiqCore

/// S12-04: dieselben Regeln, nach denen Rezepte ausgewählt werden, müssen auch
/// schon geplante Rezepte beurteilen.
final class RecipeRestrictionTests: XCTestCase {

    private func recipe(
        tags: [RecipeDietaryTag] = [],
        allergens: [RecipeAllergen] = [],
        verified: Bool = true
    ) -> Recipe {
        Recipe(id: "r", nameKey: "t.r", mealTypes: [.lunch], dietaryTags: tags, allergens: allergens,
               allergenVerified: verified, halalVerifiedBy: nil, servings: 1, prepMinutes: 5, ingredients: [])
    }

    func testListsEveryViolatedFilterInStableOrder() {
        let preferences = UserNutritionPreferences(
            dietaryStyle: .vegan, requiresHalal: true,
            allergenExclusions: [.nuts, .lactose, .soy], excludedRecipeIDs: ["r"]
        )
        XCTAssertEqual(
            preferences.restrictions(violatedBy: recipe(tags: [.containsPork], allergens: [.nuts, .lactose])),
            [.excludedRecipe, .dietaryStyle(.vegan), .halal, .allergen(.lactose), .allergen(.nuts)]
        )
    }

    func testMatchingRecipeHasNoRestrictions() {
        let preferences = UserNutritionPreferences(dietaryStyle: .vegetarian, requiresHalal: true, allergenExclusions: [.nuts])
        XCTAssertEqual(preferences.restrictions(violatedBy: recipe(tags: [.vegan], allergens: [.soy])), [])
    }

    func testUnverifiedAllergensOnlyCountWithAnActiveAllergenFilter() {
        let unverified = recipe(verified: false)
        XCTAssertEqual(UserNutritionPreferences().restrictions(violatedBy: unverified), [])
        XCTAssertEqual(
            UserNutritionPreferences(allergenExclusions: [.eggs]).restrictions(violatedBy: unverified),
            [.allergensUnverified]
        )
    }
}
