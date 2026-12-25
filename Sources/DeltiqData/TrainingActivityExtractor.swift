#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// SwiftData-Glue zwischen echten `WorkoutSession`/`ExerciseLog`-Objekten
/// und dem reinen `TrainingLoadAggregator` (DeltiqCore).
///
/// Krafttrainings-Kennzahlen via `SessionAggregator.totals` nur auf den
/// Kraft-Anteil (`loggedSets.filter { !$0.resolvedIsCardio }`) —
/// `session.totalVolumeKg`/`totalSets` zaehlen Cardio-Saetze mit.
public enum TrainingActivityExtractor {

    public static func extract(from sessions: [WorkoutSession]) -> [TrainingActivity] {
        sessions.filter(\.isRealWorkout).map { session in
            // Cardio via loggedSets (nicht workingSetLogs): ein Warm-up-Lauf vor
            // einem Krafttraining ist eine echte Ausdauer-Aktivitaet und darf
            // nicht herausgefiltert werden. loggedSets schliesst bereits nie
            // ausgefuellte Platzhalter aus (isEmptyPlaceholder), was ausreicht.
            // workingSetLogs bleibt fuer Kraft korrekt (nur echte Arbeitssaetze).
            let cardioLogs = session.loggedSets.filter(\.resolvedIsCardio)
            let runningLogs = cardioLogs.filter { $0.resolvedEnduranceSportKind == .running }
            let cyclingLogs = cardioLogs.filter { $0.resolvedEnduranceSportKind == .cycling }
            let ambiguousLogs = cardioLogs.filter { $0.resolvedEnduranceSportKind == nil }

            let runningDistances = runningLogs.compactMap(\.distanceKm)
            let runningDurations = runningLogs.compactMap(\.durationSeconds)
            let pace = CardioPace.totals(runningLogs.map(\.paceSample), keepWalkingOnlySessions: false)

            let strengthSets = session.workingSetLogs
                .filter { !$0.resolvedIsCardio }
                .map { SessionAggregator.LoggedSet(weightKg: $0.weight, reps: $0.reps) }
            let strengthTotals = SessionAggregator.totals(for: strengthSets)

            return TrainingActivity(
                date: session.startTime,
                runningDistanceKm: runningDistances.isEmpty ? nil : runningDistances.reduce(0, +),
                runningDurationSeconds: runningDurations.isEmpty ? nil : runningDurations.reduce(0, +),
                isRunning: !runningLogs.isEmpty,
                isCrossTrainingOnly: !cyclingLogs.isEmpty,
                hasAmbiguousCardio: !ambiguousLogs.isEmpty,
                hasStrengthActivity: session.containsStrengthWork,
                strengthSetCount: strengthTotals.setCount,
                strengthVolumeKg: strengthTotals.volumeKg,
                runningPaceDistanceKm: pace?.distanceKm ?? 0,
                runningPaceDurationSeconds: pace?.durationSeconds ?? 0
            )
        }
    }
}

extension ExerciseLog {
    /// Eingabe fuer `CardioPace`.
    public var paceSample: CardioPace.Sample {
        CardioPace.Sample(
            exerciseName: resolvedExerciseName, distanceKm: distanceKm, durationSeconds: durationSeconds)
    }
}
#endif
