import Foundation

/// Alle Onboarding-Antworten, die fuer die Planempfehlung zaehlen - EINE Eingabe fuer `OnboardingView` und fuer die
/// Testmatrix (`OnboardingPlanMatrixTests`), damit beide wirklich denselben Weg gehen.
public struct OnboardingPlanRequest: Sendable, Equatable {
    public let goal: TrainingGoal
    /// `nil` = Verlauf noch nicht beantwortet; gilt (wie im Onboarding bisher) als erfahren.
    public let track: ExperienceTrack?
    /// Die vom Nutzer gewaehlten Trainingstage pro Woche (`weeklyGoal`).
    public let days: Int
    public let environment: EnvironmentType
    /// Der effektive Planungskontext (Gym-Annahme eingerechnet) - Vorschau, Matching und Plan sehen dasselbe Profil.
    public let equipmentContext: EquipmentPlanningContext
    /// Die bis zur Bestaetigung der Ausstattung LEERE Legacy-Projektion (`derivedLegacyEquipment`); nur fuer den
    /// Katalog-Filter des `PlanMatchmaker`.
    public let confirmedLegacyEquipment: Set<Equipment>
    public let enduranceModality: EnduranceModality?
    /// Vom Nutzer VORGEGEBENE Einheitsdauer; `nil` = keine Vorgabe (Onboarding-Normalfall).
    public let sessionMinutes: Int?
    /// Ausgewerteter Start-Check; `nil` = keiner gemacht (der generierte Plan rechnet dann mit `.conservative`).
    public let baselineBands: BaselineBands?
    public let firstWeekIntensity: FirstWeekIntensity?
    /// Der Nutzer hat bewusst die HOECHSTZAHL harter Tage statt der Empfehlung gewaehlt (`WeeklyLoadPolicy`); sonst gilt
    /// die Empfehlung. Wird in der Onboarding-Auswahl der Frequenz bestaetigt.
    public let useMaximumTrainingDays: Bool
        useMaximumTrainingDays: Bool = false,
        trainingFocus: TrainingFocus = .balanced
    ) {
        self.goal = goal
        self.track = track
        self.days = days
        self.environment = environment
        self.equipmentContext = equipmentContext
        self.confirmedLegacyEquipment = confirmedLegacyEquipment
        self.enduranceModality = enduranceModality
        self.sessionMinutes = sessionMinutes
        self.baselineBands = baselineBands
        self.firstWeekIntensity = firstWeekIntensity
        self.useMaximumTrainingDays = useMaximumTrainingDays
            activeRecoveryDays: shape.activeRecoveryDays,
            trainingFocus: request.trainingFocus
        )
        let result = PlanGenerator.generate(from: input)
        guard !result.days.isEmpty, !result.days.contains(where: { $0.spec.exercises.isEmpty }) else {
            return .conflict(.noExercises)
        }
        return .generated(GeneratedPlanRecommendation(input: input, result: result))
    }
}
