import Foundation

/// Deterministischer Tagesplan-Generator ohne SwiftData-Abhängigkeit.
/// Gleiche Inputs → gleiche Outputs (Calendar.ordinality-Seed).
public enum MealPlanGenerator {

    /// Generiert einen Tagesplan.
    /// - Parameters:
    ///   - date: Tag für den geplant wird.
    ///   - mealTypes: Gewünschte Mahlzeit-Slots in Reihenfolge.
    ///   - preferences: Ernährungspräferenzen (Stil, Allergene, Ausschlüsse).
    ///   - dailyCalorieGoalKcal: Kalorienziel. Nil = kein Kalorienziel.
    ///   - dailyProteinGoalG: Proteinziel in Gramm. Nil = kein Proteinziel.
    ///   - dailyCarbGoalG: Kohlenhydratziel in Gramm. Nil = kein KH-Ziel.
    ///   - dailyFatGoalG: Fettziel in Gramm. Nil = kein Fettziel.
    ///   - recentRecipeIDs: In den letzten Tagen verwendete IDs — werden wenn möglich vermieden.
    ///   - recipeCatalog: Vollständige Rezeptliste (RecipeCatalogData.all).
    ///   - foodCatalog: Lebensmittelkatalog für Nährwertberechnung (FoodCatalogData.all).
    ///                  Erforderlich wenn ein Ernährungsziel gesetzt ist; leeres Array erzeugt Warnung.
    /// - Returns: Tagesplan oder `.noSuitableRecipe` wenn für einen Slot kein Rezept passt.
    public static func generate(
        for date: Date,
        mealTypes: [MealType],
        preferences: UserNutritionPreferences,
        dailyCalorieGoalKcal: Int?,
        dailyProteinGoalG: Double? = nil,
        dailyCarbGoalG: Double? = nil,
        dailyFatGoalG: Double? = nil,
        recentRecipeIDs: Set<String>,
        recipeCatalog: [Recipe],
        foodCatalog: [FoodCatalogItem] = []
    ) -> Result<DailyMealPlanValue, MealPlanGenerationError> {

        var assignments: [MealPlanAssignmentValue] = []
        var warning: String?
        let dayNumber = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 1
        var assignedIDs: Set<String> = []

        for (slotIndex, mealType) in mealTypes.enumerated() {
            let suitable = eligibleRecipes(in: recipeCatalog, for: mealType, preferences: preferences)

            guard !suitable.isEmpty else {
                return .failure(.noSuitableRecipe(mealType: mealType))
            }

            if suitable.count < 2 {
                let w = MealPlanWarning.onlyOneRecipe(mealType).code
                warning = warning.map { $0 + " | " + w } ?? w
            }

            let fresh = suitable.filter { !recentRecipeIDs.contains($0.id) && !assignedIDs.contains($0.id) }
            let noRecent = fresh.isEmpty ? suitable.filter { !assignedIDs.contains($0.id) } : fresh
            let pool = noRecent.isEmpty ? suitable : noRecent

            let recipe = pool[spreadIndex(day: dayNumber, slot: slotIndex, count: pool.count)]
            assignedIDs.insert(recipe.id)
            assignments.append(MealPlanAssignmentValue(
                recipeID: recipe.id,
                mealType: mealType,
                portionMultiplier: 1.0
            ))
        }

        let hasAnyGoal = [dailyCalorieGoalKcal.map(Double.init), dailyProteinGoalG, dailyCarbGoalG, dailyFatGoalG]
            .contains { ($0 ?? 0) > 0 }
        if hasAnyGoal {
            let (scaled, scaleWarning) = scaleToNutritionGoals(
                assignments,
                calorieGoalKcal: dailyCalorieGoalKcal,
                proteinGoalG: dailyProteinGoalG,
                carbGoalG: dailyCarbGoalG,
                fatGoalG: dailyFatGoalG,
                recipes: recipeCatalog,
                foodCatalog: foodCatalog
            )
            assignments = scaled
            if let w = scaleWarning {
                warning = warning.map { $0 + " | " + w } ?? w
            }
        }

        return .success(DailyMealPlanValue(
            date: date,
            assignments: assignments,
            insufficientSelectionWarning: warning
        ))
    }

    /// Rezepte aus den Plaenen der `days` Tage vor `date` - die Eingabe fuer `recentRecipeIDs`.
    public static func recentRecipeIDs(
        in plans: [(date: Date, recipeIDs: [String])],
        before date: Date,
        days: Int = 3,
        calendar: Calendar = .current
    ) -> Set<String> {
        let end = calendar.startOfDay(for: date)
        guard let start = calendar.date(byAdding: .day, value: -days, to: end) else { return [] }
        return Set(plans.filter { $0.date >= start && $0.date < end }.flatMap(\.recipeIDs))
    }

    /// Fester Zufall aus Tag und Slot (SplitMix64). Ein fester Faktor wie "Tag × 37" faellt bei Poolgroesse 37 weg und
    /// liefert dann an den meisten Tagen dasselbe Rezept (Review AN1-02).
    private static func spreadIndex(day: Int, slot: Int, count: Int) -> Int {
        var value = UInt64(bitPattern: Int64(day &* 16 &+ slot)) &+ 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Int(value % UInt64(count))
    }

    /// Wählt eine einzelne Alternative für einen Slot.
    ///
    /// Auswahlstrategie: Seed-basiert (normalerweise aktuelle Zeit) — wiederholte Aufrufe
    /// mit verschiedenen Seeds liefern unterschiedliche Ergebnisse. Tests übergeben
    /// einen festen Seed für deterministische Resultate.
    ///
    /// - Parameters:
    ///   - mealType: Der Slot, für den eine Alternative gesucht wird.
    ///   - currentID: Die aktuell zugewiesene Rezept-ID — wird immer ausgeschlossen.
    ///   - otherPlanIDs: IDs aus anderen Slots desselben Plans — werden bevorzugt
    ///                   ausgeschlossen, aber nicht hart, wenn kein frisches Rezept übrig bleibt.
    ///   - catalog: Vollständige Rezeptliste.
    ///   - preferences: Ernährungspräferenzen (Stil, Allergene, Ausschlüsse).
    ///   - seed: Auswahlseed. Standard: aktuelle Unix-Zeit in Sekunden.
    /// - Returns: Ein geeignetes alternatives Rezept, oder `nil` wenn keines verfügbar ist.
    public static func alternativeRecipe(
        for mealType: MealType,
        excluding currentID: String,
        preferExcluding otherPlanIDs: Set<String> = [],
        from catalog: [Recipe],
        preferences: UserNutritionPreferences,
        seed: Int = Int(Date().timeIntervalSinceReferenceDate)
    ) -> Recipe? {
        let eligible = eligibleRecipes(in: catalog, for: mealType, preferences: preferences)
            .filter { $0.id != currentID }
        guard !eligible.isEmpty else { return nil }
        let fresh = eligible.filter { !otherPlanIDs.contains($0.id) }
        let pool = fresh.isEmpty ? eligible : fresh
        return pool[abs(seed) % pool.count]
    }

    // MARK: - Internal (internal for testability)

    /// Liefert alle Rezepte, die für `mealType` und `preferences` geeignet sind.
    /// Unbekannte Allergeninformationen (allergenVerified=false) werden bei aktivem
    /// Allergenfilter sicher ausgeschlossen.
    public static func eligibleRecipes(
        in catalog: [Recipe],
        for mealType: MealType,
        preferences: UserNutritionPreferences
    ) -> [Recipe] {
        catalog.filter { recipe in
            recipe.mealTypes.contains(mealType) && preferences.restrictions(violatedBy: recipe).isEmpty
        }
    }

    /// Ernährungsweise-Hierarchie: vegan ⊂ vegetarisch ⊂ pescetarisch ⊂ omnivor.
    /// Ein rein veganes Rezept gilt als vegetarisch und pescetarisch;
    /// ein vegetarisches gilt als pescetarisch — auch ohne redundante Tags.
    static func matchesDietaryStyle(_ recipe: Recipe, style: DietaryStyle) -> Bool {
        switch style {
        case .omnivor:
            return true
        case .vegan:
            return recipe.dietaryTags.contains(.vegan)
        case .vegetarian:
            return recipe.dietaryTags.contains(.vegetarian) || recipe.dietaryTags.contains(.vegan)
        case .pescetarian:
            return recipe.dietaryTags.contains(.pescetarian)
                || recipe.dietaryTags.contains(.vegetarian)
                || recipe.dietaryTags.contains(.vegan)
        }
    }

    /// Skaliert alle Portionen auf denselben Faktor (siehe `PortionScaling`), geklemmt auf [0.5, 2.5].
    ///
    /// Unbekannte Nährwerte: eine Dimension mit unbekanntem Basiswert wird NICHT
    /// als 0 gewertet — sie fließt nicht in den Faktor ein, und ein Hinweis
    /// wird ausgegeben. Unbekannte Nährwerte dürfen nie die Skalierung verzerren.
    static func scaleToNutritionGoals(
        _ assignments: [MealPlanAssignmentValue],
        calorieGoalKcal: Int?,
        proteinGoalG: Double?,
        carbGoalG: Double?,
        fatGoalG: Double?,
        recipes: [Recipe],
        foodCatalog: [FoodCatalogItem]
    ) -> (assignments: [MealPlanAssignmentValue], warning: String?) {

        guard !foodCatalog.isEmpty else {
            return (assignments, MealPlanWarning.catalogMissing.code)
        }

        var values: [NutrientValues] = []
        // Eine fehlgeschlagene Nährwertberechnung (z. B. unbekannte Zutat) darf
        // den Basiswert nicht still auf 0 schrumpfen lassen — Skalierung wäre falsch.
        var anyCalculationFailed = false

        for a in assignments {
            guard let recipe = recipes.first(where: { $0.id == a.recipeID }) else { continue }
            guard case .success(let n) = RecipeNutritionCalculator.nutrients(for: recipe, catalog: foodCatalog)
            else { anyCalculationFailed = true; continue }
            values.append(n)
        }

        let basis = anyCalculationFailed
            ? NutrientValues(kcal: .unknown, proteinG: .unknown, carbsG: .unknown, fatG: .unknown)
            : NutrientValues.sum(values)
        guard let scaling = PortionScaling(
            calorieGoal: calorieGoalKcal, proteinGoal: proteinGoalG, carbGoal: carbGoalG, fatGoal: fatGoalG,
            nutrients: basis
        ) else {
            return (assignments, MealPlanWarning.scalingImpossible.code)
        }
        let scale = min(max(scaling.factor, 0.5), 2.5)

        var warnings: [MealPlanWarning] = []
        if basis.partiallyKnown { warnings.append(.nutrientsIncomplete) }
        if let conflict = scaling.conflict {
            warnings.append(.goalConflict(min: conflict.lowerBound, max: conflict.upperBound,
                                          followsCalories: scaling.followsCalories))
        }

        let scaled = assignments.map {
            MealPlanAssignmentValue(recipeID: $0.recipeID, mealType: $0.mealType, portionMultiplier: scale)
        }
        return (scaled, MealPlanWarning.text(warnings))
    }
}
