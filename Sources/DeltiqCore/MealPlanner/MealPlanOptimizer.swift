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
    /// Nil wenn keine Warnung. Nutzerorientierter Text, Deutsch.
    public let warning: String?

    public var hasChanges: Bool { changes.contains { $0.hasChange } }
}

public enum OptimizationError: Error, Equatable {
    case noGoalSet
    case noAssignments
}

/// Deterministischer Tagesplan-Optimierer. Pure-function ohne SwiftData-Abhängigkeit.
///
/// Passt Portionsfaktoren uniform an, um Kalorien- und Makroziele zu erreichen.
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

        guard calorieGoal != nil || proteinGoal != nil || carbGoal != nil || fatGoal != nil else {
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

        // Schritt 3: Gewichteten Skalierungsfaktor berechnen.
        // Unbekannte Dimensionen fließen nicht als 0 ein (OFF-01).
        var multipliers: [(value: Double, weight: Double)] = []
        var hasUnknownDimensions = false

        if let goal = calorieGoal {
            if let v = basisTotals.kcal.value, v > 0 { multipliers.append((Double(goal) / v, 1.0)) }
            else { hasUnknownDimensions = true }
        }
        if let goal = proteinGoal {
            if let v = basisTotals.proteinG.value, v > 0 { multipliers.append((goal / v, 1.0)) }
            else { hasUnknownDimensions = true }
        }
        if let goal = carbGoal {
            if let v = basisTotals.carbsG.value, v > 0 { multipliers.append((goal / v, 0.5)) }
            else { hasUnknownDimensions = true }
        }
        if let goal = fatGoal {
            if let v = basisTotals.fatG.value, v > 0 { multipliers.append((goal / v, 0.5)) }
            else { hasUnknownDimensions = true }
        }

        var warning: String?
        if hasUnresolvableSlots || hasUnknownDimensions {
            warning = "Einige Nährwerte sind unbekannt. Optimierung nur teilweise möglich."
        }

        // Kein nutzbarer Multiplikator → Nährwerte vollständig unbekannt.
        guard !multipliers.isEmpty else {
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
                warning: "Nährwertangaben unvollständig: Portionsskalierung nicht möglich."
            ))
        }

        let totalWeight = multipliers.reduce(0.0) { $0 + $1.weight }
        let rawScaleFactor = multipliers.reduce(0.0) { $0 + $1.value * $1.weight } / totalWeight

        if multipliers.count >= 2 {
            let values = multipliers.map(\.value)
            if let minM = values.min(), let maxM = values.max(), maxM - minM > 0.4 {
                let conflict = String(format: "Zielkonflikt: Portionsgrößen-Spannung ×%.1f–×%.1f.", minM, maxM)
                warning = warning.map { $0 + " | " + conflict } ?? conflict
            }
        }

        // Schritt 4: Pro Slot — neuen Portionsfaktor (0.5-Schritte, [0.5, 5.0]) und Nährwerte.
        var changes: [OptimizedPlanProposal.SlotChange] = []
        var proposedComponents: [NutrientValues] = []

        for slot in resolvedSlots {
            let rawProposed = slot.originalMultiplier * rawScaleFactor
            var proposed = min(max((rawProposed / 0.5).rounded() * 0.5, 0.5), 5.0)
            // Unpassendes Rezept ohne Ersatz: nie mehr davon vorschlagen als schon geplant.
            if !slot.restrictions.isEmpty && slot.resolvedRecipeID == slot.originalRecipeID {
                proposed = min(proposed, slot.originalMultiplier)
            }

            let proposedNutrients = nutrients(slot.resolvedRecipeID, proposed)
            // Wie in Schritt 2: ein nicht aufloesbarer Slot traegt als
            // voll-unbekannter Platzhalter bei statt zu entfallen (Modul 17).
            proposedComponents.append(proposedNutrients ?? unknown)

            changes.append(OptimizedPlanProposal.SlotChange(
                mealType: slot.mealType,
                currentRecipeID: slot.originalRecipeID,
                proposedRecipeID: slot.resolvedRecipeID,
                currentMultiplier: slot.originalMultiplier,
                proposedMultiplier: proposed,
                currentNutrients: slot.currentNutrients,
                proposedNutrients: proposedNutrients,
                restrictions: slot.restrictions
            ))
        }

        let proposedTotals = NutrientValues.sum(proposedComponents)

        return .success(OptimizedPlanProposal(
            changes: changes,
            currentTotals: currentTotals,
            proposedTotals: proposedTotals,
            warning: warning
        ))
    }
}
