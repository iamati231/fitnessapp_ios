import Foundation

extension PlanGenerator {

    /// Baukasten-Plan, der vor dem Start-Check gebaut wurde: Trainingsarten, Tage und Geraete bleiben, Uebungswahl und
    /// Dosis folgen dem Check. Aendert der Check nichts, bleibt `current` samt eigenen Aenderungen stehen, statt sie beim
    /// Neurechnen zu verlieren. Nichts heisst: mit und ohne Check entsteht derselbe Plan, und der Check schliesst keine
    /// Uebung aus `current` aus und dosiert keine neu.
    /// `nil`: mit dem Check bliebe kein Tag, fiele ein Trainingstag weg oder bliebe ein Tag ohne Uebung.
    public static func applyingStartCheck(
        _ assessment: BaselineAssessment, to current: Result, input: PlanGeneratorInput
    ) -> (input: PlanGeneratorInput, result: Result)? {
        let bands = BaselineAssessmentEvaluator.evaluate(assessment)
        let checked = input.withStartCheck(
            bands: bands, safetyStatus: assessment.safetyStatus, firstWeekIntensity: assessment.desiredFirstWeekIntensity)
        let result = generate(from: checked)
        guard !result.days.isEmpty else { return nil }
        let unchecked = generate(from: input)
        // `current` kann Uebungen enthalten, die in keiner der beiden Erzeugungen vorkommen (getauscht oder aus einem
        // neuen Vorschlag). Die darf der Check weder ausschliessen ... (Was der Generator trotz Check selbst waehlt -
        // die Lueckenfueller fuer Langhantel und Kettlebell, die es bei Beschwerden nicht gibt - schliesst er nicht aus.)
        let stillOffered = Set(checked.selections.flatMap {
            strengthPool(
                for: $0, baselineBands: bands, safetyStatus: checked.baselineSafetyStatus,
                equipmentProfile: checked.equipmentProfile
            ).map(\.name)
        })
        let excludesAnExercise = current.days.flatMap(\.spec.exercises).contains { exercise in
            guard !exercise.isCardio, !stillOffered.contains(exercise.name),
                  let library = ExerciseLibraryData.byName[exercise.name]
            else { return false }
            return !ExerciseAlternativeFinder.meetsBaseline(library, bands: bands)
        }
        // ... noch neu dosieren. Was die bisherigen Baender schon dosiert haben, zaehlt nicht; die Aktive Erholung
        // dosiert der Generator nie.
        let notYetDosed = current.days.map(\.spec).filter { !ActiveRecoveryDay.isRecoveryDay($0) }.map { day in
            day.withExercises(day.exercises.filter {
                !ReturnerDosing.baselineApplies(to: $0, bands: input.baselineBands)
            })
        }
        let wouldDose = ReturnerDosing.baselineDoses(
            notYetDosed, bands: bands, track: checked.experienceTrack, firstWeekIntensity: checked.firstWeekIntensity)
        if result.days.map(\.spec) == unchecked.days.map(\.spec), !excludesAnExercise, !wouldDose {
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
