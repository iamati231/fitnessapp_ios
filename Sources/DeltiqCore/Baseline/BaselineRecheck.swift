import Foundation

/// Regeln, um den Start-Check nach dem Onboarding im Profil nachzuholen oder zu korrigieren.
public enum BaselineRecheck {

    /// Was die Profil-Zeile ueber den gespeicherten Check sagt.
    public enum Status: Equatable, Sendable {
        case missing
        case recorded(Date)
        /// Alter Check ohne Sicherheitsfrage: `BaselineAssessmentEvaluator` dosiert damit alles sehr vorsichtig.
        case needsRedo
    }

    public static func status(of assessment: BaselineAssessment?) -> Status {
        guard let assessment else { return .missing }
        return assessment.safetyStatus == nil ? .needsRedo : .recorded(assessment.date)
    }

    /// Wie im Onboarding: Erfahrene bekommen nur die Selbsteinschaetzung.
    public static func offersGuidedTest(for track: ExperienceTrack?) -> Bool {
        track != .experienced
    }

    /// Die Frage nach der ersten Woche stellt nur das Onboarding, danach wirkt sie nirgends mehr.
    /// Beim Nachholen bleibt der gespeicherte Wunsch stehen; alles andere kommt vom neuen Check.
    public static func keepingFirstWeekWish(of previous: BaselineAssessment?, in new: BaselineAssessment) -> BaselineAssessment {
        var result = new
        if let previous { result.desiredFirstWeekIntensity = previous.desiredFirstWeekIntensity }
        return result
    }
}
