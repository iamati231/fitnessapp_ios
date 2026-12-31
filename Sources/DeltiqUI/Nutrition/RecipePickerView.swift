#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData

/// Phase 4.5: Sheet zum Austauschen eines geplanten Rezepts.
/// Zeigt alle fuer `mealType` und `preferences` geeigneten Alternativen —
/// ausser dem aktuell zugewiesenen Rezept.
/// Ernährungstagebuch-Eintraege werden niemals beruehrt (strukturelle Trennung).
@available(iOS 17.0, macOS 14.0, *)
struct RecipePickerView: View {

    let mealType: MealType
    let currentRecipeID: String
    let preferences: UserNutritionPreferences
    let onSelect: (Recipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""

    private let recipeCatalog: [Recipe] = RecipeCatalogData.all
    private let foodCatalog: [FoodCatalogItem] = FoodCatalogData.all

    private var alternatives: [Recipe] {
        let eligible = MealPlanGenerator.eligibleRecipes(in: recipeCatalog, for: mealType, preferences: preferences)
            .filter { $0.id != currentRecipeID }
        guard !searchText.isEmpty else { return eligible }
        let query = searchText.lowercased()
        return eligible.filter {
            String(localized: String.LocalizationValue($0.nameKey), bundle: .module)
                .lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "tab.nutrition", bundle: .module).uppercased(with: .current),
                title: String(localized: "mealPlanner.picker.title", bundle: .module),
                onBack: { dismiss() }
            )
            searchBar
            Group {
                if alternatives.isEmpty {
                    emptyState
                } else {
                    recipeList
                }
            }
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.Deltiq.textSecondary)
            TextField(
                String(localized: "mealPlanner.picker.searchPlaceholder", bundle: .module),
                text: $searchText
            )
            .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.Deltiq.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var recipeList: some View {
        List(alternatives) { recipe in
            Button {
                onSelect(recipe)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: String.LocalizationValue(recipe.nameKey), bundle: .module))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    if let n = nutrients(for: recipe),
                       let kcal = n.kcal.value {
                        Text("\(kcal.truncated(to: 0).formattedNoDecimals) kcal")
                            .font(.caption)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                    }
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("mealPlanner.picker.empty", bundle: .module)
                .font(.system(size: 15))
                .foregroundStyle(Color.Deltiq.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func nutrients(for recipe: Recipe) -> NutrientValues? {
        if case .success(let v) = RecipeNutritionCalculator.nutrients(for: recipe, catalog: foodCatalog) {
            return v
        }
        return nil
    }
}
#endif
