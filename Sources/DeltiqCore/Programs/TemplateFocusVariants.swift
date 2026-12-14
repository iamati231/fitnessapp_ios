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

    /// Tausch-Regeln je Template-ID und Fokus.
    public static let swaps: [String: [TrainingFocus: [FocusSwap]]] = [

        "full_body": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Skull Crusher"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Hammer Curl"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
            ],
        ],

        "full_body_3x_experienced": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Skull Crusher"],
                          candidates: ["Lying Leg Curl"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Hammer Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Lying Leg Curl"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
            ],
        ],

        "fat_loss_fullbody": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Skull Crusher"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Hammer Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Incline Dumbbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
            ],
            .upperBody: [],
        ],

        "home_gym_hero": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Lateral Raise"],
                          candidates: ["Dumbbell Bulgarian Split Squat", "Dumbbell Lunges"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Dumbbell Seated Triceps Extension"],
                          candidates: ["Dumbbell Lunges"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Dumbbell Curl"],
                          candidates: ["Dumbbell Bulgarian Split Squat", "Goblet Squat"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Dumbbell Triceps Kickback"],
                          candidates: ["Goblet Squat", "Dumbbell Lunges"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell Romanian Deadlift"],
                          candidates: ["Dumbbell Curl", "Hammer Curl"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Dumbbell Lunges"],
                          candidates: ["Lateral Raise", "Dumbbell Reverse Fly"]),
            ],
        ],

        "push_pull_legs": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell Seated Triceps Extension"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Hammer Curl"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Cable Overhead Triceps Extension"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Triceps Dips"],
                          candidates: ["Bodyweight Squat", "Bodyweight Lunges"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Cable Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Incline Dumbbell Curl"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Barbell Standing Calf Raise"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
                FocusSwap(dayIndex: 5, replaceAnyOf: ["Seated Calf Press"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
            ],
        ],

        "push_pull_legs_7x": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell Seated Triceps Extension"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Hammer Curl"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Cable Overhead Triceps Extension"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Triceps Dips"],
                          candidates: ["Bodyweight Squat", "Bodyweight Lunges"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Cable Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Incline Dumbbell Curl"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Barbell Standing Calf Raise"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
                FocusSwap(dayIndex: 5, replaceAnyOf: ["Seated Calf Press"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
            ],
        ],

        "upper_lower": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Skull Crusher"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Hammer Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Lying Leg Curl"],
                          candidates: ["Reverse Cable Fly", "Lateral Raise"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Barbell Standing Calf Raise"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Leg Extension"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Seated Calf Press"],
                          candidates: ["Hammer Curl", "Dumbbell Seated Triceps Extension"]),
            ],
        ],

        "arnold_split": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell Flat Fly"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Cable Crossover"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Skull Crusher"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Hammer Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Seated Calf Press", "Lying Leg Curl"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Pec Deck"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Machine Chest Press"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Cable Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Dumbbell Seated Triceps Extension"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Concentration Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Cable Overhead Triceps Extension"],
                          candidates: ["Seated Calf Press", "Lying Leg Curl"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Leg Extension"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Barbell Standing Calf Raise"],
                          candidates: ["Hammer Curl", "Dumbbell Seated Triceps Extension"]),
                FocusSwap(dayIndex: 5, replaceAnyOf: ["Dumbbell Bulgarian Split Squat"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
                FocusSwap(dayIndex: 5, replaceAnyOf: ["Lying Leg Curl"],
                          candidates: ["Reverse Cable Fly", "Lateral Raise"]),
            ],
        ],

        "bro_split": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell Incline Fly"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Cable Crossover"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Chest Dips"],
                          candidates: ["Bodyweight Squat", "Bodyweight Lunges"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Cable Seated Row"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Dumbbell One-Arm Row"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Front Raise"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 2, replaceAnyOf: ["Dumbbell Reverse Fly"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Incline Dumbbell Curl"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Skull Crusher"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Cable Triceps Pushdown"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 3, replaceAnyOf: ["Dumbbell Seated Triceps Extension"],
                          candidates: ["Seated Calf Press", "Lying Leg Curl"]),
            ],
            .upperBody: [
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Lying Leg Curl"],
                          candidates: ["Lateral Raise", "Cable Lateral Raise"]),
                FocusSwap(dayIndex: 4, replaceAnyOf: ["Barbell Standing Calf Raise"],
                          candidates: ["Hammer Curl", "Dumbbell Seated Triceps Extension"]),
            ],
        ],

        "full_body_1x": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Cable Seated Row"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Cable Pulldown"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Plank"],
                          candidates: ["Bodyweight Squat", "Bodyweight Lunges"]),
            ],
            .upperBody: [],
        ],

        "full_body_2x": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Bent-Over Row"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Barbell Curl"],
                          candidates: ["Lying Leg Curl", "Leg Extension"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Dumbbell Shoulder Press"],
                          candidates: ["Leg Extension", "Seated Calf Press"]),
            ],
            .upperBody: [],
        ],

        "home_gym_1x": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell Pullover"],
                          candidates: ["Dumbbell Bulgarian Split Squat", "Dumbbell Lunges"]),
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Plank"],
                          candidates: ["Dumbbell Bulgarian Split Squat", "Dumbbell Lunges"]),
            ],
            .upperBody: [],
        ],

        "home_gym_2x": [
            .lowerBody: [
                FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell One-Arm Row"],
                          candidates: ["Dumbbell Bulgarian Split Squat", "Dumbbell Lunges"]),
                FocusSwap(dayIndex: 1, replaceAnyOf: ["Chest-Supported Dumbbell Row"],
                          candidates: ["Dumbbell Lunges", "Goblet Squat"]),
            ],
            .upperBody: [],
        ],
    ]
}
