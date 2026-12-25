import Foundation

extension PlanGenerator {

    /// Baukasten-Plan, der vor dem Start-Check gebaut wurde: Trainingsarten, Tage und Geraete bleiben, Uebungswahl und
    /// Dosis folgen dem Check. Aendert der Check weder Baender noch Dosis, bleibt `current` samt eigenen Aenderungen
    /// stehen, statt sie beim Neurechnen zu verlieren.
    /// `nil`: mit dem Check bliebe kein Tag, fiele ein Trainingstag weg oder bliebe ein Tag ohne Uebung.
    public static func applyingStartCheck(
        _ assessment: BaselineAssessment, to current: Result, input: PlanGeneratorInput
    ) -> (input: PlanGeneratorInput, result: Result)? {
        let checked = input.withStartCheck(
            bands: BaselineAssessmentEvaluator.evaluate(assessment),
            firstWeekIntensity: assessment.desiredFirstWeekIntensity
        )
        let isDosedDown = { (input: PlanGeneratorInput) in
            ReturnerDosing.applies(track: input.experienceTrack, firstWeekIntensity: input.firstWeekIntensity)
        }
        if checked.baselineBands == input.baselineBands, isDosedDown(checked) == isDosedDown(input) {
            return (checked, current)
        }
        let result = generate(from: checked)
        // Eine Trainingsart ohne passende Uebung faellt beim Erzeugen still weg. Verglichen wird mit der Erzeugung ohne
        // Check, nicht mit `current`: darin kann der Nutzer Tage geaendert haben.
        guard !result.days.isEmpty, result.days.count == generate(from: input).days.count,
              !result.days.contains(where: { $0.spec.exercises.isEmpty })
        else { return nil }
        return (checked, result)
    }
}
