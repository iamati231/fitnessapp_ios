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
    /// Sicherheitsantwort aus demselben Check, siehe `PlanGeneratorInput.baselineSafetyStatus`.
    public let baselineSafetyStatus: SafetyStatus?
    public let firstWeekIntensity: FirstWeekIntensity?
    /// Der Nutzer hat bewusst die HOECHSTZAHL harter Tage statt der Empfehlung gewaehlt (`WeeklyLoadPolicy`); sonst gilt
    /// die Empfehlung. Wird in der Onboarding-Auswahl der Frequenz bestaetigt.
    public let useMaximumTrainingDays: Bool
    /// Schwerpunkt-Phase B: Fokus wird gespeichert und durchgereicht; Phase C wertet ihn im Generator aus.
    public let trainingFocus: TrainingFocus

    public init(
        goal: TrainingGoal, track: ExperienceTrack?, days: Int, environment: EnvironmentType,
        equipmentContext: EquipmentPlanningContext, confirmedLegacyEquipment: Set<Equipment>,
        enduranceModality: EnduranceModality?, sessionMinutes: Int? = nil,
        baselineBands: BaselineBands? = nil, baselineSafetyStatus: SafetyStatus? = nil,
        firstWeekIntensity: FirstWeekIntensity? = nil,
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
        self.baselineSafetyStatus = baselineSafetyStatus
        self.firstWeekIntensity = firstWeekIntensity
        self.useMaximumTrainingDays = useMaximumTrainingDays
        self.trainingFocus = trainingFocus
    }

    /// Wie viele HARTE Tage der Plan bekommt (`WeeklyLoadPolicy`): bei vielen freien Tagen weniger als `days`.
    public var trainingDays: Int {
        WeeklyLoadPolicy.trainingDays(available: days, track: track, useMaximum: useMaximumTrainingDays)
    }

    /// Weicht die Empfehlung von den freien Tagen ab, erklaert und bestaetigt der Nutzer das (`nil` = nichts zu bestaetigen).
    public var frequencyDeviation: WeeklyLoadPolicy.Deviation? {
        WeeklyLoadPolicy.deviation(available: days, track: track)
    }

    /// Fuer wie viele Tage der Vorlagenkatalog gefragt wird: Einsteiger und Wiedereinsteiger bekommen eine Vorlage fuer ihre
    /// harten Tage (eine Dreitage-Vorlage fuer fuenf freie Tage), Erfahrene fuer ihre freien Tage - der 7-Tage-Katalogplan
    /// fuehrt seinen Erholungstag selbst (`ActiveRecoveryDay`).
    public var matchingDays: Int {
        switch track {
        case .starter, .returner: return trainingDays
        case .experienced, nil: return days
        }
    }

    /// Die Antworten, mit denen der `PlanMatchmaker` den Katalog filtert.
    public var quizAnswers: QuizAnswers {
        QuizAnswers(
            goal: goal, experience: (track ?? .experienced).asExperienceLevel, preferredDays: matchingDays,
            environment: environment, equipmentPreferences: confirmedLegacyEquipment,
            equipmentProfile: equipmentContext.effectiveProfile, enduranceModality: enduranceModality,
            sessionMinutes: sessionMinutes
        )
    }
}

/// Ein aus den Onboarding-Antworten erzeugter Plan, wenn der Katalog keine passende Vorlage hat. Traegt genau das Paar,
/// das `PlanGeneratorInstantiator.createPlan` und der Plan-Builder (`onGenerated`) ohnehin austauschen.
public struct GeneratedPlanRecommendation: Sendable {
    public let input: PlanGeneratorInput
    public let result: PlanGenerator.Result

    /// Tage mit hartem Training (Kraft oder Ausdauer).
    public var trainingDayCount: Int {
        result.days.filter { !ActiveRecoveryDay.isRecoveryDay($0.spec) }.count
    }
    public var recoveryDayCount: Int { result.days.count - trainingDayCount }
}

/// Eine Kombination, fuer die es auch mit dem Generator keinen Plan gibt - der Nutzer sieht den Grund und waehlt, wie es
/// weitergeht (nie ein stilles "Fertig ohne Plan").
public enum OnboardingPlanConflict: Sendable, Equatable {
    /// Die gewaehlte Ausdauerform braucht mehr Tage, als der Nutzer hat (z.B. Hybrid mit Laufen UND Radfahren an 2 Tagen).
    case tooFewDays(GoalDrivenPlanSelectionBuilder.DistributionConflict)
    /// Der Generator fand fuer Ausstattung und Start-Check keine Uebungen. Der Katalog laesst das heute nie eintreten;
    /// es ist die Absicherung gegen einen leeren Plan ohne Erklaerung.
    case noExercises
}

public enum OnboardingPlanRecommendation: Sendable {
    /// Mindestens eine passende Katalog-Vorlage; `templates.first` ist die Top-Empfehlung.
    case template(PlanMatchmaker.RankedPlanResult)
    /// Keine passende Vorlage: ein aus den Antworten erzeugter Plan.
    case generated(GeneratedPlanRecommendation)
    case conflict(OnboardingPlanConflict)
}

/// P0 Onboarding-Planempfehlung: der EINE produktive Empfehlungsweg. Vorher endete eine fehlende Katalog-Vorlage in
/// einem leeren Ergebnis (38 von 70 Kombinationen aus Ziel x Tage x Anfaenger/Wiedereinsteiger) und das Onboarding bot
/// nur noch einen Plan-Builder-Knopf an. Jetzt: passende kuratierte Vorlage (`PlanMatchmaker`) -> sonst ein eigener Plan
/// aus denselben Antworten (`WeeklyLoadPolicy` + `GoalDrivenPlanSelectionBuilder` + `PlanGenerator`, dieselben Bausteine
/// wie der Plan-Builder) -> sonst ein sichtbarer Konflikt.
public enum OnboardingPlanRecommender {
    /// Einheitsdauer, mit der der Plan-Builder startet (`PlanBuilderView.sessionDurationMinutes`) - EINE Zahl, damit
    /// "Anpassen" im Onboarding exakt den empfohlenen Plan zeigt.
    public static let defaultSessionMinutes = 45

    /// Die Katalog-Rangliste fuer die Antworten - der Matchmaker-Teil von `recommend`, auch fuer die Onboarding-Liste
    /// (Top-Karte, Alternativen): EINE Berechnung, kein zweiter Aufruf mit anderen Argumenten.
    public static func rankedTemplates(for request: OnboardingPlanRequest) -> PlanMatchmaker.RankedPlanResult {
        PlanMatchmaker.rankPlansDetailed(
            for: request.quizAnswers, templates: ProgramTemplates.all, experienceTrack: request.track
        )
    }

    public static func recommend(_ request: OnboardingPlanRequest) -> OnboardingPlanRecommendation {
        let ranked = rankedTemplates(for: request)
        if !ranked.templates.isEmpty { return .template(ranked) }
        return generate(request)
    }

    /// Der Plan aus den Antworten - auch fuer sich nutzbar, wenn der Nutzer bewusst keine Vorlage will.
    public static func generate(_ request: OnboardingPlanRequest) -> OnboardingPlanRecommendation {
        if let conflict = GoalDrivenPlanSelectionBuilder.distributionConflict(
            goal: request.goal, enduranceModality: request.enduranceModality, totalDaysPerWeek: request.days
        ) {
            return .conflict(.tooFewDays(conflict))
        }
        // Dieselben Werte wie der eingebettete Plan-Builder: Erfahrung aus dem Track, Ausstattung aus dem effektiven
        // Planungskontext (nicht aus der bis zur Bestaetigung leeren Legacy-Projektion).
        let experience = (request.track ?? .experienced).asExperienceLevel.asDifficultyLevel
        let preferences = request.equipmentContext.builderEquipmentPreferences
        let shape = WeeklyLoadPolicy.shape(
            goal: request.goal, enduranceModality: request.enduranceModality, totalDaysPerWeek: request.days,
            sessionDurationMinutes: request.sessionMinutes ?? defaultSessionMinutes, experience: experience,
            equipmentPreferences: preferences, track: request.track,
            useMaximumTrainingDays: request.useMaximumTrainingDays
        )
        let input = PlanGeneratorInput(
            selections: shape.selections,
            equipmentPreferences: preferences,
            usesFixedWeekdays: false,
            trainingGoal: request.goal,
            baselineBands: request.baselineBands ?? .conservative,
            baselineSafetyStatus: request.baselineSafetyStatus,
            equipmentProfile: request.equipmentContext.effectiveProfile,
            experienceTrack: request.track,
            firstWeekIntensity: request.firstWeekIntensity,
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
