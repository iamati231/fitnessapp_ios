import Foundation

/// Zwischenstand des Onboardings: wird die App mittendrin beendet, geht es mit denselben Antworten
/// weiter (Review OB-18). Nicht gemerkt werden die Planwahl (ausser "Ohne Plan") und die Angaben zu
/// anderen Trainingsorten.
public struct OnboardingDraft: Codable, Equatable, Sendable {
    public var step: Int
    public var profileSex: BodyFormulaProfile
    /// `nil` = noch kein Datum gewaehlt.
    public var birthDate: Date?
    public var heightCm: Double?
    public var firstName: String
    public var currentWeightKg: Double?
    public var goalWeightKg: Double?
    public var environment: EnvironmentType
    public var trainingGoal: TrainingGoal
    public var coachingTone: CoachingTone
    public var trainingFocus: TrainingFocus
    public var weeklyGoal: Int
    public var enduranceModality: EnduranceModality?
    public var trainingHistoryAnswer: TrainingHistoryAnswer?
    public var pauseLength: PauseLength
    public var priorExperienceDuration: PriorExperienceDuration
    public var baselineAssessment: BaselineAssessment?
    public var equipmentProfile: UserEquipmentProfile
    public var equipmentConfirmed: Bool
    public var planSkipped: Bool

    public init(
        step: Int, profileSex: BodyFormulaProfile, birthDate: Date?, heightCm: Double?, firstName: String,
        currentWeightKg: Double?, goalWeightKg: Double?, environment: EnvironmentType, trainingGoal: TrainingGoal,
        coachingTone: CoachingTone, trainingFocus: TrainingFocus, weeklyGoal: Int,
        enduranceModality: EnduranceModality?, trainingHistoryAnswer: TrainingHistoryAnswer?,
        pauseLength: PauseLength, priorExperienceDuration: PriorExperienceDuration,
        baselineAssessment: BaselineAssessment?, equipmentProfile: UserEquipmentProfile,
        equipmentConfirmed: Bool, planSkipped: Bool
    ) {
        self.step = step
        self.profileSex = profileSex
        self.birthDate = birthDate
        self.heightCm = heightCm
        self.firstName = firstName
        self.currentWeightKg = currentWeightKg
        self.goalWeightKg = goalWeightKg
        self.environment = environment
        self.trainingGoal = trainingGoal
        self.coachingTone = coachingTone
        self.trainingFocus = trainingFocus
        self.weeklyGoal = weeklyGoal
        self.enduranceModality = enduranceModality
        self.trainingHistoryAnswer = trainingHistoryAnswer
        self.pauseLength = pauseLength
        self.priorExperienceDuration = priorExperienceDuration
        self.baselineAssessment = baselineAssessment
        self.equipmentProfile = equipmentProfile
        self.equipmentConfirmed = equipmentConfirmed
        self.planSkipped = planSkipped
    }

    public static let defaultsKey = "onboarding_draft"

    public static func load(from defaults: UserDefaults = .standard) -> OnboardingDraft? {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(OnboardingDraft.self, from: $0) }
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    public static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
