import Foundation

/// Phase D: Datenmodell fuer Schwerpunkt-Varianten (Exercise-Tausch je nach Fokus).

public struct FocusSwap: Sendable {
    public let dayIndex: Int
    public let replaceAnyOf: [String]
    public let candidates: [String]

    public init(dayIndex: Int, replaceAnyOf: [String], candidates: [String]) {
        self.dayIndex = dayIndex
        self.replaceAnyOf = replaceAnyOf
        self.candidates = candidates
    }
}

public struct FocusSwapUsage: Sendable, Equatable {
    public let dayIndex: Int
    public let originalName: String
    public let usedName: String

    public init(dayIndex: Int, originalName: String, usedName: String) {
        self.dayIndex = dayIndex
        self.originalName = originalName
        self.usedName = usedName
    }
}

public enum FocusOutcome: Sendable, Equatable {
    case notRequested
    case applied(count: Int)
    case exempt(reasonKey: String)
    case nothingCompatible
}

public enum TemplateFocusVariants {
    /// Templates, die grundsaetzlich keinen Schwerpunkt-Tausch erhalten.
    public static let exempt: [String: String] = [
        "powerlifting_5x5":           "template.focus.exempt.powerlifting",
        "powerlifting_3x5":           "template.focus.exempt.powerlifting",
        "bodyweight_mastery":         "template.focus.exempt.bodyweightOnly",
        "bodyweight_1x":              "template.focus.exempt.bodyweightOnly",
        "bodyweight_2x":              "template.focus.exempt.bodyweightOnly",
        "hybrid_beginner":            "template.focus.exempt.hybrid",
        "hybrid_balanced":            "template.focus.exempt.hybrid",
        "hybrid_performance":         "template.focus.exempt.hybrid",
        "crossfit_bodyweight_rx":     "template.focus.exempt.timeFormat",
        "crossfit_bodyweight_scaled": "template.focus.exempt.timeFormat",
        "crossfit_weighted":          "template.focus.exempt.timeFormat",
        "kettlebell_beginner":        "template.focus.exempt.timeFormat",
        "kettlebell_advanced":        "template.focus.exempt.timeFormat",
        "kettlebell_complexes":       "template.focus.exempt.timeFormat",
    ]

    /// Tausch-Regeln je Template-ID und Fokus. Task 11 befuellt diesen Katalog.
    public static let swaps: [String: [TrainingFocus: [FocusSwap]]] = [:]
}
