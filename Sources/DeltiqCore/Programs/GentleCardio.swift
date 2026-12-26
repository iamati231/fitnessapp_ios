import Foundation

/// Der Start-Check entschaerft Ausdauereinheiten: bei gemeldeten Beschwerden, bei einem alten Check ohne
/// Sicherheitsantwort oder wenn nur zuegiges Gehen geht (`BaselineBands.cardio == .veryLow`), wird aus jedem Lauf ein
/// lockerer Lauf von hoechstens `maxMinutes`; Radfahren wird auf dieselbe Dauer gekuerzt. Selbst gewaehlte Zeitformate
/// bleiben.
enum GentleCardio {
    static let maxMinutes = 20
    static let rationale = "key:planBuilder.rationale.cardio.gentle"

    static func applies(_ bands: BaselineBands?) -> Bool { bands?.cardio == .veryLow }

    /// Dauer einer Einheit, wie `PlanGenerator` sie erzeugt.
    static func minutes(for selection: PlanGeneratorTypeSelection, bands: BaselineBands?) -> Int {
        applies(bands) && selection.kind.isCardio && selection.timeFormat == nil
            ? min(selection.sessionDurationMinutes, maxMinutes)
            : selection.sessionDurationMinutes
    }

    /// Die Lauf-Einheiten der Vorlagen. Die kurzen Rad-, Laufband- und Stepper-Teile am Ende von Kraft-Tagen gehoeren
    /// nicht dazu.
    private static let runNames: Set<String> = ["Easy Run", "Long Run", "Tempo Run", "Intervals"]

    /// Ein Vorlagen-Tag. Ein Cardio-Tag mit umgebautem Lauf heisst wie der lockere Tag der Vorlagen: einen eigenen Namen
    /// wuerde `LibrarySeeder.backfillCustomNamesIfNeeded` als Nutzer-Umbenennung festschreiben.
    static func gentled(_ day: DaySpec) -> DaySpec {
        guard day.timeFormat == nil else { return day }
        let exercises = day.exercises.map(gentled)
        guard exercises != day.exercises else { return day }
        let changed = day.withExercises(exercises)
        return day.type == .cardio ? changed.renamed("Easy Run", localizationKey: "plan.day.easyRun") : changed
    }

    /// Ein- und Auslaufen (`role`) bleibt, wie es ist.
    private static func gentled(_ spec: ExerciseSpec) -> ExerciseSpec {
        guard spec.role == .workingSet, runNames.contains(spec.name) else { return spec }
        return ExerciseSpec(
            name: "Easy Run", sets: 1, repsMin: spec.repsMin, repsMax: spec.repsMax,
            restSeconds: 0, targetRir: 0, isCardio: true,
            targetDurationMinutes: min(spec.targetDurationMinutes ?? maxMinutes, maxMinutes),
            enduranceSportKind: .running, coachingRationale: rationale)
    }
}

public extension ProgramTemplate {
    /// Die Tage mit den Namen, die der uebernommene Plan traegt - fuer die Wochen-Vorschau ohne Substitutions-Lauf.
    func previewDays(for bands: BaselineBands?) -> [DaySpec] {
        GentleCardio.applies(bands) ? days.map(GentleCardio.gentled) : days
    }
}

public extension PlanGeneratorInput {
    /// Geplante Trainingszeit je Woche in Minuten.
    var weeklyTrainingMinutes: Int {
        selections.reduce(0) { $0 + $1.daysPerWeek * GentleCardio.minutes(for: $1, bands: baselineBands) }
    }
}
