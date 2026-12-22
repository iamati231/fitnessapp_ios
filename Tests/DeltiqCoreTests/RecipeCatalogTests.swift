import XCTest
@testable import DeltiqCore

/// Prueft, dass die mitgelieferte recipes.json laedt, valide IDs enthaelt
/// und die redaktionellen Sicherheits-Invarianten einhält.
final class RecipeCatalogTests: XCTestCase {

    func testCatalogLoads_atLeastTwentyFiveRecipes() {
        XCTAssertGreaterThanOrEqual(
            RecipeCatalogData.all.count, 25,
            "recipes.json muss mindestens 25 Rezepte enthalten (Phase 2)"
        )
    }

    func testAllIngredientIDs_existInFoodCatalog() {
        let catalogIDs = Set(FoodCatalogData.all.map(\.id))
        for recipe in RecipeCatalogData.all {
            for ingredient in recipe.ingredients {
                XCTAssertTrue(
                    catalogIDs.contains(ingredient.ingredientID),
                    "Unbekannte Zutaten-ID '\(ingredient.ingredientID)' in Rezept '\(recipe.id)'"
                )
            }
        }
    }

    // MARK: - Halal-Invariante: kein Schwein, kein Alkohol

    private static let porkIngredientIDs: Set<String> = [
        "pork_tenderloin_raw", "pork_tenderloin_cooked", "pork_chop_raw", "pork_mince_raw",
        "ham_cooked", "bacon_raw", "salami", "sausage_bratwurst", "frankfurter_sausage"
    ]
    private static let alcoholIngredientIDs: Set<String> = ["beer", "red_wine", "white_wine"]

    func testPorkAndAlcoholIngredientsCarryTheMatchingTag() {
        for recipe in RecipeCatalogData.all {
            let ids = Set(recipe.ingredients.map(\.ingredientID))
            if !ids.isDisjoint(with: Self.porkIngredientIDs) {
                XCTAssertTrue(recipe.dietaryTags.contains(.containsPork),
                              "Rezept '\(recipe.id)' enthaelt Schweinefleisch, hat aber nicht das Tag .containsPork")
            }
            if !ids.isDisjoint(with: Self.alcoholIngredientIDs) {
                XCTAssertTrue(recipe.dietaryTags.contains(.containsAlcohol),
                              "Rezept '\(recipe.id)' enthaelt Alkohol, hat aber nicht das Tag .containsAlcohol")
            }
        }
    }

    func testPorkAndAlcoholListsClassifyEveryMatchingFoodCatalogItem() {
        let catalogIDs = Set(FoodCatalogData.all.map(\.id))
        let known = Self.porkIngredientIDs.union(Self.alcoholIngredientIDs)
        XCTAssertTrue(known.isSubset(of: catalogIDs),
                      "Unbekannte Zutaten-IDs in den Schwein/Alkohol-Listen: \(known.subtracting(catalogIDs).sorted())")
        let suspectWords: Set<String> = ["pork", "ham", "bacon", "salami", "sausage", "wine", "beer"]
        let unclassified = catalogIDs.subtracting(known).filter { id in
            !Set(id.split(separator: "_").map(String.init)).isDisjoint(with: suspectWords)
        }
        XCTAssertTrue(unclassified.isEmpty,
                      "Zutat mit Schwein/Alkohol im Namen muss in porkIngredientIDs/alcoholIngredientIDs eingeordnet werden: \(unclassified.sorted())")
    }

    func testHalalFilterKeepsRecipesForEveryMealTypeAndNoPorkOrAlcohol() {
        let prefs = UserNutritionPreferences(requiresHalal: true)
        let forbidden = Self.porkIngredientIDs.union(Self.alcoholIngredientIDs)
        for mealType in MealType.allCases {
            let eligible = MealPlanGenerator.eligibleRecipes(in: RecipeCatalogData.all, for: mealType, preferences: prefs)
            XCTAssertFalse(eligible.isEmpty, "Halal-Modus findet kein Rezept fuer \(mealType.rawValue)")
            for recipe in eligible {
                XCTAssertTrue(Set(recipe.ingredients.map(\.ingredientID)).isDisjoint(with: forbidden),
                              "Halal-Rezept '\(recipe.id)' enthaelt Schwein oder Alkohol")
            }
        }
    }

    // MARK: - Allergen-Invariante (DEL-Ernährungsplaner, Spec §3)

    func testAllFiveTestRecipes_haveAllergenVerifiedTrue() {
        let expected = ["chicken_rice_bowl", "oatmeal_berry_skyr", "red_lentil_soup",
                        "greek_yogurt_bowl", "tuna_salad"]
        let byID = Dictionary(uniqueKeysWithValues: RecipeCatalogData.all.map { ($0.id, $0) })
        for id in expected {
            let recipe = byID[id]
            XCTAssertNotNil(recipe, "Testrezept '\(id)' fehlt in recipes.json")
            XCTAssertTrue(
                recipe?.allergenVerified ?? false,
                "Testrezept '\(id)' muss allergenVerified=true haben"
            )
        }
    }

    func testNutritionCalculable_forAllVerifiedRecipes() {
        let catalog = FoodCatalogData.all
        for recipe in RecipeCatalogData.all {
            let result = RecipeNutritionCalculator.nutrients(for: recipe, catalog: catalog)
            if case .failure(let err) = result {
                XCTFail("Naehrwertberechnung fuer '\(recipe.id)' schlug fehl: \(err)")
            }
        }
    }

    // MARK: - Phase-2-Validierung

    func testAllRecipeIDs_areUnique() {
        let ids = RecipeCatalogData.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "Rezept-IDs muessen eindeutig sein")
    }

    func testAllIngredientAmounts_arePositive() {
        for recipe in RecipeCatalogData.all {
            for ingredient in recipe.ingredients {
                XCTAssertGreaterThan(
                    ingredient.amountGrams, 0,
                    "Rezept '\(recipe.id)', Zutat '\(ingredient.ingredientID)': amountGrams muss > 0 sein"
                )
            }
        }
    }

    func testAllRecipes_haveAtLeastOneServing() {
        for recipe in RecipeCatalogData.all {
            XCTAssertGreaterThanOrEqual(
                recipe.servings, 1,
                "Rezept '\(recipe.id)': servings muss >= 1 sein"
            )
        }
    }

    func testAllRecipes_haveAtLeastOneMealType() {
        for recipe in RecipeCatalogData.all {
            XCTAssertFalse(
                recipe.mealTypes.isEmpty,
                "Rezept '\(recipe.id)': mealTypes darf nicht leer sein"
            )
        }
    }

    func testExactlyFiveRecipes_haveAllergenVerifiedTrue() {
        // Allowlist aller redaktionell geprueften Rezepte (allergenVerified=true).
        // Kriterium: ausschliesslich einfache Ganzkost-Zutaten ohne versteckte Allergene
        // (keine Fertigsaucen, kein Sojasauce, kein Kaeseprodukt mit unklarer Herkunft).
        // Neues Rezept hier eintragen ERST nach tatsaechlicher Pruefung jeder Zutat.
        let verifiedIDs = RecipeCatalogData.all.filter(\.allergenVerified).map(\.id).sorted()
        let expected = [
            "apple_carrot_snack",
            "banana_rice_porridge",
            "beef_pepper_rice",
            "buckwheat_breakfast_bowl",
            "buckwheat_veggie_bowl",
            "chicken_broccoli_potato",
            "chicken_buckwheat_bowl",
            "chicken_potato_hash",
            "chicken_rice_bowl",
            "cod_vegetable_plate",
            "greek_yogurt_bowl",
            "lamb_rice_bowl",
            "mixed_berry_bowl",
            "mixed_fruit_bowl",
            "oatmeal_berry_skyr",
            "red_lentil_soup",
            "tuna_salad",
            "tuna_vegetable_salad",
            "turkey_sweet_potato_bowl",
            "turkey_zucchini_tomato",
        ].sorted()
        XCTAssertEqual(verifiedIDs, expected,
            "Nur redaktionell geprueft Rezepte duerfen allergenVerified=true haben — neue Rezepte hier eintragen.")
    }
}
