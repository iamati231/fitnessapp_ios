import Foundation

/// Die vier Ernährungsfilter des Profils in ihrer gespeicherten Form, samt Spalten in der Sicherung.
public struct NutritionFilterFields: Equatable, Sendable {
    public var dietaryStyleRaw: String
    public var requiresHalal: Bool
    public var allergenExclusionsRaw: [String]
    public var excludedRecipeIDsRaw: [String]

    public init(
        dietaryStyleRaw: String = DietaryStyle.omnivor.rawValue,
        requiresHalal: Bool = false,
        allergenExclusionsRaw: [String] = [],
        excludedRecipeIDsRaw: [String] = []
    ) {
        self.dietaryStyleRaw = dietaryStyleRaw
        self.requiresHalal = requiresHalal
        self.allergenExclusionsRaw = allergenExclusionsRaw
        self.excludedRecipeIDsRaw = excludedRecipeIDsRaw
    }

    public static let csvHeaders = [
        "meal_plan_dietary_style", "meal_plan_requires_halal",
        "meal_plan_allergen_exclusions", "meal_plan_excluded_recipe_ids"
    ]

    /// Reihenfolge wie `csvHeaders`.
    public var csvCells: [String] {
        [
            dietaryStyleRaw,
            CSVWriter.bool(requiresHalal),
            allergenExclusionsRaw.joined(separator: ";"),
            excludedRecipeIDsRaw.joined(separator: ";")
        ]
    }

    /// Filter nach einem Import.
    /// Ersetzen: die Sicherung gilt; was ihr fehlt (ältere Sicherungen), bleibt wie vor dem Löschen.
    /// Ergänzen: die Filter werden nie lockerer.
    public static func afterImport(
        previous: NutritionFilterFields?, row: CSVRow, replacing: Bool
    ) -> NutritionFilterFields {
        let base = previous ?? NutritionFilterFields()
        let imported = base.overwritten(by: row)
        return replacing ? imported : base.combinedStrictly(with: imported)
    }

    private func overwritten(by row: CSVRow) -> NutritionFilterFields {
        var result = self
        let style = row["meal_plan_dietary_style"]
        if DietaryStyle(rawValue: style) != nil { result.dietaryStyleRaw = style }
        // `bool` liest eine leere Zelle als false - das darf Halal nicht abschalten.
        if !row["meal_plan_requires_halal"].isEmpty, let halal = row.bool("meal_plan_requires_halal") {
            result.requiresHalal = halal
        }
        if row.fields["meal_plan_allergen_exclusions"] != nil {
            result.allergenExclusionsRaw = Self.list(row["meal_plan_allergen_exclusions"])
        }
        if row.fields["meal_plan_excluded_recipe_ids"] != nil {
            result.excludedRecipeIDsRaw = Self.list(row["meal_plan_excluded_recipe_ids"])
        }
        return result
    }

    private func combinedStrictly(with other: NutritionFilterFields) -> NutritionFilterFields {
        NutritionFilterFields(
            dietaryStyleRaw: Self.rank(other.dietaryStyleRaw) < Self.rank(dietaryStyleRaw)
                ? other.dietaryStyleRaw : dietaryStyleRaw,
            requiresHalal: requiresHalal || other.requiresHalal,
            allergenExclusionsRaw: Set(allergenExclusionsRaw).union(other.allergenExclusionsRaw).sorted(),
            excludedRecipeIDsRaw: Set(excludedRecipeIDsRaw).union(other.excludedRecipeIDsRaw).sorted()
        )
    }

    /// Kleiner = strenger: vegan, vegetarisch, pescetarisch, omnivor.
    private static func rank(_ raw: String) -> Int {
        switch DietaryStyle(rawValue: raw) ?? .omnivor {
        case .vegan: return 0
        case .vegetarian: return 1
        case .pescetarian: return 2
        case .omnivor: return 3
        }
    }

    private static func list(_ raw: String) -> [String] {
        raw.split(separator: ";").map(String.init)
    }
}
