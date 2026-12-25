import XCTest
@testable import DeltiqCore

/// S12-04: Der Optimierer behielt Rezepte, die nach einem neuen Ausschluss nicht
/// mehr passen, und hob ihre Portion bis zum Fünffachen an.
final class MealPlanOptimizerRestrictionTests: XCTestCase {

    private let food = FoodCatalogItem(
        id: "chicken", nameKey: "t.chicken", category: .meat,
        kcalPer100g: 165, proteinPer100g: 31, carbsPer100g: 0, fatPer100g: 3.6
    )

    private func lunch(_ id: String, grams: Double, allergens: [RecipeAllergen] = []) -> Recipe {
        Recipe(id: id, nameKey: "t.\(id)", mealTypes: [.lunch], dietaryTags: [], allergens: allergens,
               allergenVerified: true, halalVerifiedBy: nil, servings: 1, prepMinutes: 5,
               ingredients: [RecipeIngredient(ingredientID: "chicken", amountGrams: grams)])
    }

    private var dairy: Recipe { lunch("dairy", grams: 100, allergens: [.lactose]) }  // 165 kcal
    private var free: Recipe { lunch("free", grams: 200) }                          // 330 kcal

    private func optimize(_ planned: [String], catalog: [Recipe], goal: Int) throws -> OptimizedPlanProposal {
        try MealPlanOptimizer.optimize(
            assignments: planned.map { (recipeID: $0, mealType: .lunch, portionMultiplier: 1.0) },
            calorieGoal: goal, proteinGoal: nil, carbGoal: nil, fatGoal: nil,
            recipeCatalog: catalog, foodCatalog: [food],
            preferences: UserNutritionPreferences(allergenExclusions: [.lactose])
        ).get()
    }

    func testViolatingRecipeIsReplacedAndScaledByTheReplacement() throws {
        let proposal = try optimize(["dairy"], catalog: [dairy, free], goal: 660)
        let change = try XCTUnwrap(proposal.changes.first)

        XCTAssertEqual(change.proposedRecipeID, "free")
        XCTAssertEqual(change.restrictions, [.allergen(.lactose)])
        XCTAssertFalse(change.lacksReplacement)
        XCTAssertEqual(change.proposedMultiplier, 2.0, "Faktor aus dem Ersatz (330 kcal), nicht aus dem alten Rezept")
        XCTAssertEqual(proposal.currentTotals.kcal.value, 165, "„Vorher“ bleibt, was im Plan steht")
        XCTAssertEqual(proposal.proposedTotals.kcal.value, 660)
    }

    func testViolatingRecipeWithoutReplacementIsNeverScaledUp() throws {
        let proposal = try optimize(["dairy"], catalog: [dairy], goal: 2000)
        let change = try XCTUnwrap(proposal.changes.first)

        XCTAssertEqual(change.proposedRecipeID, "dairy")
        XCTAssertEqual(change.proposedMultiplier, 1.0)
        XCTAssertTrue(change.lacksReplacement)
        XCTAssertFalse(proposal.hasChanges)
    }

    /// `applyOptimization` ordnet Änderungen über (mealType, recipeID) zu - ein
    /// Tausch auf ein schon geplantes Rezept träfe die falsche Zuweisung.
    func testReplacementIsNeverARecipeThatIsAlreadyPlanned() throws {
        let proposal = try optimize(["free", "dairy"], catalog: [dairy, free], goal: 2000)

        XCTAssertEqual(proposal.changes.map(\.proposedRecipeID), ["free", "dairy"])
        XCTAssertEqual(proposal.changes.map(\.lacksReplacement), [false, true])
    }
}
