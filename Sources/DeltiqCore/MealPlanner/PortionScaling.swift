import Foundation

/// Gemeinsame Portionsskalierung von Generator und Optimierer, damit „Optimieren" einen passenden Plan nicht
/// verschiebt (Review AN1-04). Mit Kalorienziel bestimmen die Kalorien den Faktor, ohne es der gewichtete
/// Durchschnitt der Makroziele (Protein 1, Kohlenhydrate und Fett 0,5) - sonst lag der Plan weit ueber dem
/// Kalorienziel (Review AN1-05).
struct PortionScaling {
    /// Gewuenschter Faktor auf die Naehrwerte, aus denen er berechnet wurde (1 = passt schon).
    let factor: Double
    /// Kleinster und groesster Einzelfaktor, wenn sie um mehr als 0,4 auseinanderliegen.
    let conflict: ClosedRange<Double>?
    let followsCalories: Bool
    /// Ein gesetztes Ziel hat keinen brauchbaren Naehrwert.
    let hasUnusableGoal: Bool

    /// Ein Ziel von 0 oder weniger zaehlt wie keines (Review AN1-07). `nil`, wenn kein Ziel rechenbar ist.
    init?(calorieGoal: Int?, proteinGoal: Double?, carbGoal: Double?, fatGoal: Double?, nutrients: NutrientValues) {
        let goals: [(goal: Double?, base: Double?, weight: Double, isCalories: Bool)] = [
            (calorieGoal.map(Double.init), nutrients.kcal.value, 1, true),
            (proteinGoal, nutrients.proteinG.value, 1, false),
            (carbGoal, nutrients.carbsG.value, 0.5, false),
            (fatGoal, nutrients.fatG.value, 0.5, false),
        ]
        var parts: [(value: Double, weight: Double, isCalories: Bool)] = []
        var unusable = false
        for entry in goals {
            guard let goal = entry.goal, goal > 0 else { continue }
            guard let base = entry.base, base > 0 else {
                unusable = true
                continue
            }
            parts.append((goal / base, entry.weight, entry.isCalories))
        }
        guard let low = parts.map(\.value).min(), let high = parts.map(\.value).max() else { return nil }

        let calories = parts.first { $0.isCalories }
        let mean = parts.reduce(0.0) { $0 + $1.value * $1.weight } / parts.reduce(0.0) { $0 + $1.weight }
        factor = calories?.value ?? mean
        followsCalories = calories != nil
        conflict = high - low > 0.4 ? low...high : nil
        hasUnusableGoal = unusable
    }
}
