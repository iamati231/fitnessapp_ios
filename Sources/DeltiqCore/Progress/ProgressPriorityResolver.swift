import Foundation

public enum ProgressMetric: String, Sendable, CaseIterable {
    case strengthVolume
    case personalRecords
    case cardioPerformance
    case bodyComposition
    case workoutFrequency
    case calorieBalance
}

public enum ProgressPriorityResolver {
    public struct DataAvailability: Sendable {
        public let hasStrengthSessions: Bool
        public let hasCardioSessions: Bool
        public let hasBodyMeasurements: Bool
        /// True only when the period contains sessions that produced at least one PersonalRecordEntry.
        public let hasPersonalRecords: Bool
        public let hasNutritionLogs: Bool

        public init(
            hasStrengthSessions: Bool,
            hasCardioSessions: Bool,
            hasBodyMeasurements: Bool,
            hasPersonalRecords: Bool,
            hasNutritionLogs: Bool
        ) {
            self.hasStrengthSessions = hasStrengthSessions
            self.hasCardioSessions = hasCardioSessions
            self.hasBodyMeasurements = hasBodyMeasurements
            self.hasPersonalRecords = hasPersonalRecords
            self.hasNutritionLogs = hasNutritionLogs
        }

        public static let empty = DataAvailability(
            hasStrengthSessions: false,
            hasCardioSessions: false,
            hasBodyMeasurements: false,
            hasPersonalRecords: false,
            hasNutritionLogs: false
        )
    }

    public static func resolve(goal: TrainingGoal, data: DataAvailability) -> [ProgressMetric] {
        Array(priority(for: goal).filter { isAvailable($0, data: data) }.prefix(3))
    }

    /// Die Kennzahlen, die das Ziel in Betracht zieht - nur fuer diese muss der Aufrufer Daten suchen.
    public static func priority(for goal: TrainingGoal) -> [ProgressMetric] {
        switch goal {
        case .hypertrophy: return [.strengthVolume, .personalRecords, .workoutFrequency]
        case .strength:    return [.personalRecords, .strengthVolume, .workoutFrequency]
        case .hybrid:      return [.strengthVolume, .cardioPerformance, .bodyComposition]
        // Phase 2: Krafterhalt-Analyse (Leistungsvergleich über Phasen) hier ergänzen
        case .weightLoss:  return [.bodyComposition, .strengthVolume, .workoutFrequency]
        case .functional:  return [.workoutFrequency, .cardioPerformance, .strengthVolume]
        case .endurance:   return [.cardioPerformance, .workoutFrequency, .bodyComposition]
        }
    }

    private static func isAvailable(_ metric: ProgressMetric, data: DataAvailability) -> Bool {
        switch metric {
        case .strengthVolume:
            return data.hasStrengthSessions
        case .personalRecords:
            return data.hasPersonalRecords
        case .cardioPerformance:
            return data.hasCardioSessions
        case .bodyComposition:
            return data.hasBodyMeasurements
        case .workoutFrequency:
            return data.hasStrengthSessions || data.hasCardioSessions
        case .calorieBalance:
            return data.hasNutritionLogs
        }
    }
}
