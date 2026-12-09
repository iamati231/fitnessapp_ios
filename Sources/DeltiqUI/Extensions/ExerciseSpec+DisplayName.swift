#if canImport(SwiftUI) && canImport(UIKit)
import Foundation
import DeltiqCore

/// Ticket (Schritt-3-Vorschau, "Dadurch kann ich vor der Fertigstellung nicht
/// beurteilen, ob der Plan sinnvoll ist"): `PlanBuilderView.resultDayRow` and
/// `ProgramTemplatePickerView.dayCard` both need to render a plain-data
/// `ExerciseSpec`'s localized name and its sets/reps/time detail line.
/// Pulled out of `ProgramTemplatePickerView` (where this already existed as
/// three private instance methods) into shared, standalone functions instead
/// of writing a second copy — same reuse this module already does for
/// `timedFormatCircuitLabel`/`timedFormatDisplayName` in
/// `TimedWorkoutPlayerView.swift`.

/// DEL-118: `ExerciseSpec.name` is the German raw string from the template/
/// generator source. If it matches a library entry, resolve via that
/// entry's `localizationKey`; otherwise fall back to the raw string (custom
/// plan strings without a library match).
func localizedExerciseName(_ name: String) -> String {
    if let entry = ExerciseLibraryData.all.first(where: { $0.name == name }),
       let key = entry.localizationKey, !key.isEmpty {
        return String(localized: String.LocalizationValue(key), bundle: .module)
    }
    return name
}

/// DEL-118: format string for the detail line (sets × reps × rest) via
/// xcstrings. A timed day (`dayFormat != nil`) shows only the per-round
/// target instead — sets × reps × rest makes no sense for an AMRAP/EMOM/
/// for-time day (the clock decides the rounds, there is no fixed rest).
func detailLine(for exercise: ExerciseSpec, dayFormat: WorkoutTimeFormat?) -> String {
    if let dayFormat {
        return timedFormatCircuitLabel(
            repsMin: exercise.repsMin, isTimeBased: exercise.isTimeBased,
            sets: exercise.sets, format: dayFormat
        )
    }
    if exercise.isCardio {
        return String(format: String(localized: "workout.detail.cardio", bundle: .module), exercise.restSeconds)
    }
    let repsText = exercise.repsMin == exercise.repsMax
        ? "\(exercise.repsMin)"
        : "\(exercise.repsMin)-\(exercise.repsMax)"
    // Die Einheit gehoert zur Vorgabe (`ExerciseSpec.isTimeBased`: explizit gesetzt oder
    // Katalog-Standard) - dieselbe Quelle wie `ProgramInstantiator`, damit Vorschau und
    // gespeicherter Plan (`DayEditorView.detailLine`) dieselbe Einheit zeigen. Frueher zeigte
    // die Vorschau fuer jede Uebung "Wdh", auch fuer Haltezeiten (Plank "30-45 Wdh").
    let baseKey = exercise.isTimeBased ? "workout.detail.seconds" : "workout.detail.reps"
    let key = exercise.sets == 1 ? "\(baseKey).one" : "\(baseKey).other"
    let template = String(localized: String.LocalizationValue(key), bundle: .module)
    return template
        .replacingOccurrences(of: "%1$lld", with: "\(exercise.sets)")
        .replacingOccurrences(of: "%2$@",   with: repsText)
        .replacingOccurrences(of: "%3$lld", with: "\(exercise.restSeconds)")
}
#endif
