import XCTest
@testable import DeltiqCore

/// App-Review AN1-04, AN1-05, AN1-07: Portionsgroessen von Generator und Optimierer.
final class MealPlanPortionScalingTests: XCTestCase {

    // 100 g: 165 kcal, 31 g Protein, 0 g Kohlenhydrate, 3,6 g Fett.
    private let chicken = FoodCatalogItem(
        id: "chicken", nameKey: "t.chicken", category: .meat,
        kcalPer100g: 165, proteinPer100g: 31, carbsPer100g: 0, fatPer100g: 3.6
    )

    private var lunch: Recipe {
        Recipe(id: "lunch", nameKey: "t.lunch", mealTypes: [.lunch], dietaryTags: [], allergens: [],
               allergenVerified: true, halalVerifiedBy: nil, servings: 1, prepMinutes: 5,
               ingredients: [RecipeIngredient(ingredientID: "chicken", amountGrams: 100)])
    }

    private func generated(calories: Int? = nil, protein: Double? = nil, carbs: Double? = nil,
                           fat: Double? = nil) throws -> DailyMealPlanValue {
        try MealPlanGenerator.generate(
            for: Date(timeIntervalSince1970: 0), mealTypes: [.lunch], preferences: .init(),
            dailyCalorieGoalKcal: calories, dailyProteinGoalG: protein, dailyCarbGoalG: carbs, dailyFatGoalG: fat,
            recentRecipeIDs: [], recipeCatalog: [lunch], foodCatalog: [chicken]
        ).get()
    }

    private func optimized(multiplier: Double, calories: Int? = nil, protein: Double? = nil,
                           fat: Double? = nil) throws -> OptimizedPlanProposal {
        try MealPlanOptimizer.optimize(
            assignments: [(recipeID: "lunch", mealType: .lunch, portionMultiplier: multiplier)],
            calorieGoal: calories, proteinGoal: protein, carbGoal: nil, fatGoal: fat,
            recipeCatalog: [lunch], foodCatalog: [chicken], preferences: .init()
        ).get()
    }

    func testCalorieGoalLeadsWhenMacrosWantMore() throws {
        // Kalorien wollen x2, Protein wuerde x4 wollen: die Kalorien bestimmen.
        let plan = try generated(calories: 330, protein: 124)
        XCTAssertEqual(plan.assignments.first?.portionMultiplier ?? 0, 2.0, accuracy: 0.001)
    }

    func testMacroGoalsDecideWithoutCalorieGoal() throws {
        let plan = try generated(protein: 62)
        XCTAssertEqual(plan.assignments.first?.portionMultiplier ?? 0, 2.0, accuracy: 0.001)
    }

    func testZeroGoalCountsAsNoGoal() throws {
        let plan = try generated(calories: 330, fat: 0)
        XCTAssertEqual(plan.assignments.first?.portionMultiplier ?? 0, 2.0, accuracy: 0.001)
        XCTAssertEqual(MealPlanWarning.list(from: plan.insufficientSelectionWarning), [.onlyOneRecipe(.lunch)])
    }

    func testOnlyZeroGoalsLeaveThePortionAlone() throws {
        let plan = try generated(calories: 0, fat: 0)
        XCTAssertEqual(plan.assignments.first?.portionMultiplier, 1.0)
        XCTAssertThrowsError(try optimized(multiplier: 1.0, calories: 0, fat: 0)) { error in
            XCTAssertEqual(error as? OptimizationError, .noGoalSet)
        }
    }

    func testOptimizingAGeneratedPlanThatFitsChangesNothing() throws {
        let plan = try generated(calories: 221)
        let multiplier = try XCTUnwrap(plan.assignments.first?.portionMultiplier)

        let proposal = try optimized(multiplier: multiplier, calories: 221)

        XCTAssertFalse(proposal.hasChanges, "x\(multiplier) passt schon, halbe Schritte waeren schlechter")
        XCTAssertEqual(proposal.changes.first?.proposedMultiplier, multiplier)
        XCTAssertEqual(proposal.proposedTotals, proposal.currentTotals)
    }

    func testGoalConflictSaysThatCaloriesLead() throws {
        let plan = try generated(calories: 330, protein: 124)
        XCTAssertEqual(MealPlanWarning.list(from: plan.insufficientSelectionWarning),
                       [.onlyOneRecipe(.lunch), .goalConflict(min: 2, max: 4, followsCalories: true)])
    }

    func testWarningsSurviveStorageAndOldTextsAreDropped() {
        let warnings: [MealPlanWarning] = [
            .onlyOneRecipe(.breakfast), .catalogMissing, .nutrientsIncomplete, .scalingImpossible,
            .partialOptimization, .goalConflict(min: 0.8, max: 1.45, followsCalories: false),
        ]
        XCTAssertEqual(MealPlanWarning.list(from: MealPlanWarning.text(warnings)), warnings)
        XCTAssertNil(MealPlanWarning.text([]))
        XCTAssertEqual(MealPlanWarning.list(from: "Zielkonflikt: ×1,0–×2,0. | catalogMissing"), [.catalogMissing])
    }

    func testOptimizerStillTakesAStepThatIsCloserToTheGoal() throws {
        let proposal = try optimized(multiplier: 1.3, calories: 330)
        XCTAssertEqual(proposal.changes.first?.proposedMultiplier, 2.0)
    }

    /// AN1-17: Aus 1,37 fuehren die Knoepfe auf glatte Werte statt auf 1,87.
    func testPortionStepsLandOnHalves() {
        XCTAssertEqual(PortionStep.next(after: 1.37, up: true, maximum: 5), 1.5)
        XCTAssertEqual(PortionStep.next(after: 1.37, up: false, maximum: 5), 1.0)
        XCTAssertEqual(PortionStep.next(after: 1.5, up: true, maximum: 5), 2.0)
        XCTAssertEqual(PortionStep.next(after: 1.5, up: false, maximum: 5), 1.0)
        XCTAssertEqual(PortionStep.next(after: 0.5, up: false, maximum: 5), 0.5)
        XCTAssertEqual(PortionStep.next(after: 5.0, up: true, maximum: 5), 5.0)
        XCTAssertEqual(PortionStep.next(after: 9.8, up: true, maximum: 10), 10.0)
    }
}
