#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import DeltiqCore

/// Hinweis, dass ein Rezept gegen die Ernährungsfilter verstößt, mit den betroffenen Filtern.
@available(iOS 17.0, macOS 14.0, *)
struct RecipeRestrictionNotice: View {
    let restrictions: [RecipeRestriction]

    private var message: String {
        String(
            format: String(localized: "mealPlanner.restriction.warning", bundle: .module),
            restrictions.map(\.localizedName).joined(separator: ", ")
        )
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(Color.Deltiq.error)
    }
}

private extension RecipeRestriction {
    var localizedName: String {
        switch self {
        case .excludedRecipe: return String(localized: "mealPlanner.restriction.excluded", bundle: .module)
        case .dietaryStyle(let style): return style.localizedName
        case .halal: return String(localized: "nutrition.preferences.halal.title", bundle: .module)
        case .allergen(let allergen): return allergen.localizedName
        case .allergensUnverified: return String(localized: "mealPlanner.restriction.unverified", bundle: .module)
        }
    }
}
#endif
