import Foundation

/// Nicht-persistentes Ergebnis einer Tagesplan-Optimierung.
public struct OptimizedPlanProposal: Sendable, Identifiable {
    public let id: UUID = UUID()

    public struct SlotChange: Sendable, Identifiable {
        public let id = UUID()
        public let mealType: MealType
        public let currentRecipeID: String
        /// Vorgeschlagenes Rezept (identisch wenn kein Wechsel).
        public let proposedRecipeID: String
        public let currentMultiplier: Double
        public let proposedMultiplier: Double
        /// Nährwerte des aktuellen Rezepts bei aktuellem Portionsfaktor. Nil wenn berechenbar.
        public let currentNutrients: NutrientValues?
        /// Nährwerte des vorgeschlagenen Rezepts bei vorgeschlagenem Portionsfaktor.
        public let proposedNutrients: NutrientValues?
        /// Ernährungsfilter, gegen die das aktuelle Rezept verstößt; leer = passt.
        public let restrictions: [RecipeRestriction]

        public var recipeChanged: Bool { currentRecipeID != proposedRecipeID }
        public var multiplierChanged: Bool { currentMultiplier != proposedMultiplier }
        public var hasChange: Bool { recipeChanged || multiplierChanged }
        /// Unpassendes Rezept, für das sich kein Ersatz findet.
        public var lacksReplacement: Bool { !restrictions.isEmpty && !recipeChanged }
    }

    public let changes: [SlotChange]
    /// Aktuelle Tagessumme (aus berechnbaren Slots).
    public let currentTotals: NutrientValues
    public let proposedTotals: NutrientValues
    /// Nil wenn keine Warnung. Codes, siehe `MealPlanWarning`.
    public let warning: String?

    public var hasChanges: Bool { changes.contains { $0.hasChange } }
}

public enum OptimizationError: Error, Equatable {
    case noGoalSet
    case noAssignments
}

/// Deterministischer Tagesplan-Optimierer. Pure-function ohne SwiftData-Abhängigkeit.
///
/// Passt Portionsfaktoren uniform an (siehe `PortionScaling`), um Kalorien- oder Makroziele zu erreichen.
/// Schlägt Rezeptalternativen vor, wenn ein Slot keine berechenbaren Nährwerte hat
/// oder sein Rezept gegen die Ernährungsfilter verstößt. Ein unpassendes Rezept ohne
/// Ersatz bekommt nie eine größere Portion.
///
/// OFF-01: Unbekannte Nährwerte bleiben unbekannt. Sie fließen nicht als 0 in
/// die Skalierungsberechnung ein. Fehlende Dimensionen erzeugen eine Warnung.
/// Portionsfaktoren: Schrittweite 0.5, Bereich [0.5, 5.0].
public enum MealPlanOptimizer {

    public static func optimize(
        assignments: [(recipeID: String, mealType: MealType, portionMultiplier: Double)],
        calorieGoal: Int?,
        proteinGoal: Double?,
        carbGoal: Double?,
        fatGoal: Double?,
        recipeCatalog: [Recipe],
        foodCatalog: [FoodCatalogItem],
        preferences: UserNutritionPreferences
    ) -> Result<OptimizedPlanProposal, OptimizationError> {

        guard [calorieGoal.map(Double.init), proteinGoal, carbGoal, fatGoal].contains(where: { ($0 ?? 0) > 0 }) else {
            return .failure(.noGoalSet)
        }
        guard !assignments.isEmpty else {
            return .failure(.noAssignments)
        }

        let recipeByID = Dictionary(uniqueKeysWithValues: recipeCatalog.map { ($0.id, $0) })
        var assignedIDs = Set(assignments.map(\.recipeID))

        // Schritt 1: Jeden Slot auflösen — Nährwerte berechnen, ggf. Rezeptalternative finden.
        struct ResolvedSlot {
            let originalRecipeID: String
            let resolvedRecipeID: String  // swap candidate or identical
            let mealType: MealType
            let originalMultiplier: Double
            let currentNutrients: NutrientValues?  // nil wenn original unberechenbar
            /// Grundlage der Skalierung: bei einem Tausch wegen Filterverstoß der Ersatz,
            /// sonst `currentNutrients`.
            let basisNutrients: NutrientValues?
            let restrictions: [RecipeRestriction]
        }

        func nutrients(_ recipeID: String, _ multiplier: Double) -> NutrientValues? {
            guard let recipe = recipeByID[recipeID] else { return nil }
            return try? RecipeNutritionCalculator.nutrients(
                for: recipe, catalog: foodCatalog, portionMultiplier: multiplier).get()
        }

        var resolvedSlots: [ResolvedSlot] = []
        for a in assignments {
            let currentNutrients = nutrients(a.recipeID, a.portionMultiplier)
            let restrictions = recipeByID[a.recipeID].map { preferences.restrictions(violatedBy: $0) } ?? []
            var swapID = a.recipeID

            if currentNutrients == nil || !restrictions.isEmpty {
                let eligible = MealPlanGenerator.eligibleRecipes(
                    in: recipeCatalog, for: a.mealType, preferences: preferences)
                    .filter { $0.id != a.recipeID }
                let fresh = eligible.filter { !assignedIDs.contains($0.id) }
                // Wegen eines Filterverstoßes nie auf ein schon geplantes Rezept tauschen:
                // `applyOptimization` findet die Zuweisung über (mealType, recipeID).
                let pool = fresh.isEmpty && restrictions.isEmpty ? eligible : fresh
                if let candidate = pool.first(where: { nutrients($0.id, 1.0) != nil }) {
                    swapID = candidate.id
                }
                // Modul-17-Fix: frisch gewaehlten Swap sofort als belegt markieren,
                // sonst schlagen zwei gleichzeitig unloesbare Slots desselben
                // mealType dasselbe Ersatzrezept doppelt vor (vgl. MealPlanGenerator.generate()).
                assignedIDs.insert(swapID)
            }

            // Ein unberechenbarer Slot bleibt unbekannt, auch wenn er ersetzt wird.
            let basisNutrients = currentNutrients == nil || swapID == a.recipeID
                ? currentNutrients
                : nutrients(swapID, a.portionMultiplier)

            resolvedSlots.append(ResolvedSlot(
                originalRecipeID: a.recipeID, resolvedRecipeID: swapID,
                mealType: a.mealType, originalMultiplier: a.portionMultiplier,
                currentNutrients: currentNutrients, basisNutrients: basisNutrients,
                restrictions: restrictions
            ))
        }

        // Schritt 2: Aktuelle Tagessumme aus allen Slots. Ein unaufloesbarer
        // Slot (currentNutrients == nil) traegt als voll-unbekannter Platzhalter
        // bei statt zu entfallen - sonst wuerde er stillschweigend wie 0 gezaehlt,
        // was dem OFF-01-Vertrag oben widerspricht (Audit-Fund Modul 17).
        let unknown = NutrientValues(kcal: .unknown, proteinG: .unknown, carbsG: .unknown, fatG: .unknown)
        let currentTotals = NutrientValues.sum(resolvedSlots.map { $0.currentNutrients ?? unknown })
        let basisTotals = NutrientValues.sum(resolvedSlots.map { $0.basisNutrients ?? unknown })
        let hasUnresolvableSlots = resolvedSlots.contains { $0.currentNutrients == nil }

        // Schritt 3: Skalierungsfaktor berechnen. Unbekannte Dimensionen fließen nicht als 0 ein (OFF-01).
        func scaling(_ totals: NutrientValues) -> PortionScaling? {
            PortionScaling(calorieGoal: calorieGoal, proteinGoal: proteinGoal, carbGoal: carbGoal, fatGoal: fatGoal,
                           nutrients: totals)
        }
        let target = scaling(basisTotals)

        var warnings: [MealPlanWarning] = []
        if hasUnresolvableSlots || target?.hasUnusableGoal != false { warnings.append(.partialOptimization) }

        // Kein rechenbares Ziel → Nährwerte vollständig unbekannt.
        guard let target else {
            let unchangedChanges = resolvedSlots.map { slot in
                OptimizedPlanProposal.SlotChange(
                    mealType: slot.mealType,
                    currentRecipeID: slot.originalRecipeID,
                    proposedRecipeID: slot.resolvedRecipeID,
                    currentMultiplier: slot.originalMultiplier,
                    proposedMultiplier: slot.originalMultiplier,
                    currentNutrients: slot.currentNutrients,
                    proposedNutrients: slot.basisNutrients,
                    restrictions: slot.restrictions
                )
            }
            return .success(OptimizedPlanProposal(
                changes: unchangedChanges,
                currentTotals: currentTotals,
                proposedTotals: basisTotals,
                warning: MealPlanWarning.scalingImpossible.code
            ))
        }

        if let conflict = target.conflict {
            warnings.append(.goalConflict(min: conflict.lowerBound, max: conflict.upperBound,
                                          followsCalories: target.followsCalories))
        }

        // Schritt 4: Neue Portionsfaktoren (0.5-Schritte, [0.5, 5.0]).
        var multipliers = resolvedSlots.map { slot -> Double in
            let rawProposed = slot.originalMultiplier * target.factor
            let proposed = min(max((rawProposed / 0.5).rounded() * 0.5, 0.5), 5.0)
            // Unpassendes Rezept ohne Ersatz: nie mehr davon vorschlagen als schon geplant.
            if !slot.restrictions.isEmpty && slot.resolvedRecipeID == slot.originalRecipeID {
                return min(proposed, slot.originalMultiplier)
            }
            return proposed
        }

        // Ein nicht aufloesbarer Slot traegt wie in Schritt 2 als voll-unbekannter Platzhalter bei (Modul 17).
        func proposedSum(_ multipliers: [Double]) -> NutrientValues {
            NutrientValues.sum(zip(resolvedSlots, multipliers).map {
                nutrients($0.resolvedRecipeID, $1) ?? unknown
            })
        }

        // Halbe Schritte koennen weiter vom Ziel liegen als die jetzigen Portionen, etwa direkt nach dem
        // Erzeugen: dann bleiben die Portionen (Review AN1-04).
        if let rounded = scaling(proposedSum(multipliers)), abs(rounded.factor - 1) >= abs(target.factor - 1) {
            multipliers = resolvedSlots.map(\.originalMultiplier)
        }

        let changes = zip(resolvedSlots, multipliers).map { slot, proposed in
            OptimizedPlanProposal.SlotChange(
                mealType: slot.mealType,
                currentRecipeID: slot.originalRecipeID,
                proposedRecipeID: slot.resolvedRecipeID,
                currentMultiplier: slot.originalMultiplier,
                proposedMultiplier: proposed,
                currentNutrients: slot.currentNutrients,
                proposedNutrients: nutrients(slot.resolvedRecipeID, proposed),
                restrictions: slot.restrictions
            )
        }

        let proposedTotals = proposedSum(multipliers)

        return .success(OptimizedPlanProposal(
            changes: changes,
            currentTotals: currentTotals,
            proposedTotals: proposedTotals,
            warning: MealPlanWarning.text(warnings)
        ))
    }
}
