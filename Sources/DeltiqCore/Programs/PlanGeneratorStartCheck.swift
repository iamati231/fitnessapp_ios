import Foundation

extension PlanGenerator {

    /// Baukasten-Plan, der vor dem Start-Check gebaut wurde: Trainingsarten, Tage und Geraete bleiben, Uebungswahl und
    /// Dosis folgen dem Check. Aendert der Check nichts, bleibt `current` samt eigenen Aenderungen stehen, statt sie beim
    /// Neurechnen zu verlieren. Nichts heisst: mit und ohne Check entsteht derselbe Plan, und der Check schliesst keine
    /// Uebung aus `current` aus.
    /// `nil`: mit dem Check bliebe kein Tag, fiele ein Trainingstag weg oder bliebe ein Tag ohne Uebung.
    public static func applyingStartCheck(
        _ assessment: BaselineAssessment, to current: Result, input: PlanGeneratorInput
    ) -> (input: PlanGeneratorInput, result: Result)? {
        let bands = BaselineAssessmentEvaluator.evaluate(assessment)
        let checked = input.withStartCheck(bands: bands, firstWeekIntensity: assessment.desiredFirstWeekIntensity)
        let result = generate(from: checked)
        guard !result.days.isEmpty else { return nil }
        let unchecked = generate(from: input)
        // Selbst eingetauschte Uebungen kommen in keiner der beiden Erzeugungen vor.
        let excludesAnExercise = current.days.flatMap(\.spec.exercises).contains { exercise in
            guard !exercise.isCardio, let library = ExerciseLibraryData.byName[exercise.name] else { return false }
            return !ExerciseAlternativeFinder.meetsBaseline(library, bands: bands)
        }
        if result.days.map(\.spec) == unchecked.days.map(\.spec), !excludesAnExercise {
            return (checked, current)
        }
        // Eine Trainingsart ohne passende Uebung faellt beim Erzeugen still weg. Verglichen wird mit der Erzeugung ohne
        // Check, nicht mit `current`: darin kann der Nutzer Tage geaendert haben. Einen Tag ohne Uebung erzeugt der
        // Generator heute nicht; diese Bedingung ist ein Netz ohne Test.
        guard result.days.count == unchecked.days.count,
              !result.days.contains(where: { $0.spec.exercises.isEmpty })
        else { return nil }
        return (checked, result)
    }
}
