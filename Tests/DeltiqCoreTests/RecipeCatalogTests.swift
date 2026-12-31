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

    // MARK: - Allergen-Herleitung (vollstaendige Zutaten-Klassifikation)

    /// Bis zu diesem Review galten nur 20 Rezepte mit ausschliesslich einfachen
    /// Ganzkost-Zutaten als redaktionell geprueft; alle anderen blieben
    /// `allergenVerified=false` und wurden bei jedem aktiven Allergen-Filter
    /// sicherheitshalber ausgeschlossen, auch wenn sie den Filter-Allergen gar
    /// nicht enthielten. Jede im Katalog verwendete ingredientID ist hier
    /// einzeln nach EU-LMIV klassifiziert; ein Rezept-Allergene-Array ist die
    /// Vereinigung der Allergene seiner Zutaten. Bewusst uebervorsichtig bei
    /// mehrdeutigen Marken-/Fertigprodukten: Sojasauce → zusaetzlich gluten,
    /// Hummus/Tahini → sesame, Sojasauce/dunkle Schokolade → soy,
    /// Tomatensauce → celery, Rosinen/Datteln/Sauerkraut → sulfites.
    /// Deckt KEINE Spuren/Kreuzkontamination ab, nur was laut Zutatenliste drin ist.
    /// Neue Zutat im Katalog: hier eintragen (auch mit `[]`, falls unbedenklich),
    /// sonst schlaegt `testEveryIngredientUsedInARecipe_isClassified` fehl.
    private static let ingredientAllergens: [String: Set<RecipeAllergen>] = [
        "almond_butter": [.nuts],
        "almonds": [.nuts],
        "apple": [],
        "apricot": [],
        "asparagus_raw": [],
        "avocado": [],
        "banana": [],
        "beef_mince_cooked": [],
        "beef_mince_raw": [],
        "beef_steak_cooked": [],
        "bell_pepper_raw": [],
        "black_beans_cooked": [],
        "blueberry": [],
        "bread_wheat": [.gluten],
        "bread_whole_grain": [.gluten],
        "broccoli_cooked": [],
        "broccoli_raw": [],
        "buckwheat_cooked": [],
        "bulgur_cooked": [.gluten],
        "buttermilk": [.lactose],
        "carrot_raw": [],
        "cashews": [.nuts],
        "cauliflower_raw": [],
        "cheese_cream": [.lactose],
        "cheese_feta": [.lactose],
        "cheese_gouda": [.lactose],
        "cheese_halloumi": [.lactose],
        "cheese_mozzarella": [.lactose],
        "cheese_parmesan": [.lactose],
        "cheese_ricotta": [.lactose],
        "chia_seeds": [],
        "chicken_breast_cooked": [],
        "chicken_thigh_cooked": [],
        "chickpeas_cooked": [],
        "chili_pepper_raw": [],
        "coconut_oil": [],
        "coconut_water": [],
        "cod_cooked": [.fish],
        "corn_cooked": [],
        "cornflakes": [.gluten],
        "cottage_cheese": [.lactose],
        "couscous_cooked": [.gluten],
        "cream_heavy": [.lactose],
        "cucumber_raw": [],
        "dark_chocolate": [.soy],
        "dates_dried": [.sulfites],
        "edamame_cooked": [.soy],
        "egg_scrambled": [.eggs],
        "egg_whole_cooked": [.eggs],
        "egg_whole_raw": [.eggs],
        "eggplant_raw": [],
        "fig_fresh": [],
        "flaxseed": [],
        "garlic_raw": [],
        "granola": [.gluten, .nuts],
        "green_beans_raw": [],
        "hazelnuts": [.nuts],
        "honey": [],
        "hummus": [.sesame],
        "kale_raw": [],
        "kefir": [.lactose],
        "kidney_beans_cooked": [],
        "kiwi": [],
        "lamb_mince_raw": [],
        "leek_raw": [],
        "lemon": [],
        "lentils_cooked": [],
        "lettuce": [],
        "mango": [],
        "milk_lowfat": [.lactose],
        "milk_whole": [.lactose],
        "muesli": [.gluten, .nuts],
        "mushroom_raw": [],
        "oat_milk": [.gluten],
        "oats": [.gluten],
        "olive_oil": [],
        "olives_green": [],
        "onion_raw": [],
        "pasta_cooked": [.gluten],
        "peach": [],
        "peanut_butter": [.peanuts],
        "peas_cooked": [],
        "pistachios": [.nuts],
        "pita_bread": [.gluten],
        "pomegranate": [],
        "pork_tenderloin_cooked": [],
        "potato_cooked": [],
        "potato_raw": [],
        "pumpkin_raw": [],
        "quark_fullfat": [.lactose],
        "quark_lowfat": [.lactose],
        "quinoa_cooked": [],
        "raisins": [.sulfites],
        "raspberry": [],
        "rice_basmati_cooked": [],
        "rice_brown_cooked": [],
        "rice_cakes": [],
        "rice_noodles_cooked": [],
        "rice_white_cooked": [],
        "rice_white_raw": [],
        "rye_bread": [.gluten],
        "salmon_cooked": [.fish],
        "salmon_raw": [.fish],
        "salmon_smoked": [.fish],
        "sardines_canned_oil": [.fish],
        "sauerkraut": [.sulfites],
        "shrimp_cooked": [.shellfish],
        "shrimp_raw": [.shellfish],
        "skyr": [.lactose],
        "soy_sauce": [.gluten, .soy],
        "spinach_cooked": [],
        "spinach_raw": [],
        "strawberry": [],
        "sweet_potato_cooked": [],
        "sweet_potato_raw": [],
        "tahini": [.sesame],
        "tempeh": [.soy],
        "tofu": [.soy],
        "tomato_raw": [],
        "tomato_sauce": [.celery],
        "tortilla_wheat": [.gluten],
        "trout_raw": [.fish],
        "tuna_canned_water": [.fish],
        "turkey_breast_cooked": [],
        "walnuts": [.nuts],
        "watermelon": [],
        "white_beans_cooked": [],
        "yogurt_greek": [.lactose],
        "yogurt_natural": [.lactose],
        "zucchini_raw": [],
    ]

    func testEveryIngredientUsedInARecipe_isClassified() {
        let usedIDs = Set(RecipeCatalogData.all.flatMap { $0.ingredients.map(\.ingredientID) })
        let unclassified = usedIDs.subtracting(Self.ingredientAllergens.keys).sorted()
        XCTAssertTrue(unclassified.isEmpty,
            "Unklassifizierte Zutaten (Allergen-Risiko ungeprueft): \(unclassified) — in ingredientAllergens eintragen.")
    }

    func testRecipeAllergens_matchDerivationFromIngredients() {
        for recipe in RecipeCatalogData.all {
            let derived = Set(recipe.ingredients.flatMap { Self.ingredientAllergens[$0.ingredientID, default: []] })
            let actual = Set(recipe.allergens)
            XCTAssertEqual(actual, derived,
                "Rezept '\(recipe.id)': allergens \(actual.map(\.rawValue).sorted()) weicht ab von aus Zutaten hergeleitet \(derived.map(\.rawValue).sorted())")
        }
    }

    /// Review AN1-06: ein als „vegan“ markiertes Rezept enthielt Honig. Wie bei den Allergenen gelten die
    /// Zutaten: Fleisch (Kategorie), Fisch und Meeresfrüchte, Milch, Ei, Honig.
    func testDietaryTags_neverContradictTheIngredients() {
        let categories = Dictionary(uniqueKeysWithValues: FoodCatalogData.all.map { ($0.id, $0.category) })
        for recipe in RecipeCatalogData.all {
            let ids = recipe.ingredients.map(\.ingredientID)
            let allergens = Set(ids.flatMap { Self.ingredientAllergens[$0, default: []] })
            let meat = ids.contains { categories[$0] == .meat }
            let fish = !allergens.isDisjoint(with: [.fish, .shellfish])
            let dairyEggOrHoney = !allergens.isDisjoint(with: [.lactose, .eggs]) || ids.contains("honey")

            if recipe.dietaryTags.contains(.vegan) {
                XCTAssertFalse(meat || fish || dairyEggOrHoney, "\(recipe.id) ist nicht vegan")
            }
            if recipe.dietaryTags.contains(.vegetarian) {
                XCTAssertFalse(meat || fish, "\(recipe.id) ist nicht vegetarisch")
            }
            if recipe.dietaryTags.contains(.pescetarian) {
                XCTAssertFalse(meat, "\(recipe.id) ist nicht pescetarisch")
            }
        }
    }

    /// Den beiden Currys fehlt die Würzmischung in der Zutatenliste; Currypulver und -paste können
    /// Senf, Sellerie oder Krebstiere enthalten. Bis die Zutat erfasst ist, gelten sie als ungeprüft
    /// (Audit S12-01).
    private static let unverifiedRecipeIDs = ["chicken_sweet_potato_curry", "lentil_sweet_potato_curry"]

    func testOnlyTheCurryRecipesAreUnverified() {
        let unverified = RecipeCatalogData.all.filter { !$0.allergenVerified }.map(\.id).sorted()
        XCTAssertEqual(unverified, Self.unverifiedRecipeIDs,
            "Unverifizierte Rezepte werden bei JEDEM Allergen-Filter ausgeschlossen, auch wenn sie das Allergen nicht enthalten.")
    }

    func testAllergenExclusionRemovesBothCurries() {
        for allergen in [RecipeAllergen.mustard, .celery, .shellfish] {
            let prefs = UserNutritionPreferences(allergenExclusions: [allergen])
            for mealType in [MealType.lunch, .dinner] {
                let eligible = MealPlanGenerator.eligibleRecipes(in: RecipeCatalogData.all, for: mealType, preferences: prefs)
                XCTAssertFalse(eligible.isEmpty, "\(allergen.rawValue)/\(mealType.rawValue): kein Rezept mehr")
                XCTAssertTrue(Set(eligible.map(\.id)).isDisjoint(with: Self.unverifiedRecipeIDs),
                              "\(allergen.rawValue)/\(mealType.rawValue): Curry trotz Ausschluss wählbar")
            }
        }
    }
}
