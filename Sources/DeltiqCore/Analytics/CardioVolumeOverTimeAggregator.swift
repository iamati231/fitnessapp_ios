// Pure-function Wochen-Bucketing der Lauf-/Cardio-Historie - Cardio-Pendant
// zu `VolumeOverTimeAggregator` (dort explizit Cardio-ausschliessend).
// Reine Funktion, keine SwiftData-Abhaengigkeit - die SwiftData-Glue (echte
// `WorkoutSession`/`ExerciseLog` -> `LoggedSession`) lebt in
// `DeltiqData/CardioHistoryExtractor.swift`.

import Foundation

public enum CardioVolumeOverTimeAggregator {

    /// Bereits aus einer `WorkoutSession` extrahierte, klassifizierte
    /// Information - eine pro geloggter Trainingseinheit. Die drei
    /// Cardio-Klassifikations-Flags (`isRunning`/`isCrossTrainingOnly`/
    /// `hasAmbiguousCardio`) sind als EINGABE unabhaengig voneinander (der
    /// Aggregator re-deriviert ihre Prioritaet nicht selbst - das ist
    /// `CardioHistoryExtractor`s Aufgabe, siehe dortige "Running hat
    /// Vorrang"-Regel); dieser Typ vertraut den gelieferten Flags.
    public struct LoggedSession: Sendable {
        public let date: Date
        /// Summe der Lauf-Distanz dieser Session (nur `.running`-Logs).
        /// `nil`, wenn keine Lauf-Distanz bekannt ist (nicht dasselbe wie 0).
        public let runningDistanceKm: Double?
        public let runningDurationSeconds: Int?
        /// Strecke und Zeit nur fuer die Pace (siehe `CardioPace`); `nil` = die
        /// Gesamtwerte oben, `0` = keine Pace bestimmbar.
        public let runningPaceDistanceKm: Double?
        public let runningPaceDurationSeconds: Int?
        public let isRunning: Bool
        public let isCrossTrainingOnly: Bool
        public let hasAmbiguousCardio: Bool
        public let hasStrengthActivity: Bool

        public init(
            date: Date,
            runningDistanceKm: Double?,
            runningDurationSeconds: Int?,
            isRunning: Bool,
            isCrossTrainingOnly: Bool,
            hasAmbiguousCardio: Bool,
            hasStrengthActivity: Bool,
            runningPaceDistanceKm: Double? = nil,
            runningPaceDurationSeconds: Int? = nil
        ) {
            self.date = date
            self.runningDistanceKm = runningDistanceKm
            self.runningDurationSeconds = runningDurationSeconds
            self.runningPaceDistanceKm = runningPaceDistanceKm
            self.runningPaceDurationSeconds = runningPaceDurationSeconds
            self.isRunning = isRunning
            self.isCrossTrainingOnly = isCrossTrainingOnly
            self.hasAmbiguousCardio = hasAmbiguousCardio
            self.hasStrengthActivity = hasStrengthActivity
        }
    }

    /// Aggregiert die Sessions in Wochen-Buckets innerhalb von
    /// `windowStart...now`. Liefert ein lueckenloses Array - jede Woche im
    /// Fenster bekommt einen Eintrag, auch wenn alles 0/`nil` ist (ehrliche
    /// Luecken-Darstellung, identisches Prinzip wie `VolumeOverTimeAggregator`).
    public static func aggregate(
        sessions: [LoggedSession],
        windowStart: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [CardioVolumeOverTimePoint] {
        struct Bucket {
            var runningDistanceKm = 0.0
            var runningSessionCount = 0
            var longestRunKm: Double?
            var paceWeightedDurationSeconds = 0
            var paceWeightedDistanceKm = 0.0
            var crossTrainingSessionCount = 0
            var ambiguousCardioSessionCount = 0
            var strengthSessionCount = 0
        }

        // Die erste Woche zaehlt ganz, auch wenn `windowStart` mitten in ihr liegt (Review AN2-02).
        let firstWeek = weekStartFor(windowStart, calendar: calendar)
        var buckets: [Date: Bucket] = [:]
        for session in sessions {
            guard session.date >= firstWeek, session.date <= now else { continue }
            let weekStart = weekStartFor(session.date, calendar: calendar)
            var bucket = buckets[weekStart] ?? Bucket()

            if session.isRunning {
                bucket.runningSessionCount += 1
                if let km = session.runningDistanceKm {
                    bucket.runningDistanceKm += km
                    bucket.longestRunKm = max(bucket.longestRunKm ?? 0, km)
                }
                let paceKm = session.runningPaceDistanceKm ?? session.runningDistanceKm
                let paceSeconds = session.runningPaceDurationSeconds ?? session.runningDurationSeconds
                if let paceKm, let paceSeconds, paceKm > 0, paceSeconds > 0 {
                    bucket.paceWeightedDurationSeconds += paceSeconds
                    bucket.paceWeightedDistanceKm += paceKm
                }
            }
            if session.isCrossTrainingOnly { bucket.crossTrainingSessionCount += 1 }
            if session.hasAmbiguousCardio { bucket.ambiguousCardioSessionCount += 1 }
            if session.hasStrengthActivity { bucket.strengthSessionCount += 1 }

            buckets[weekStart] = bucket
        }

        var result: [CardioVolumeOverTimePoint] = []
        var cursor = firstWeek
        let upper = weekStartFor(now, calendar: calendar)
        // Hang-Fix: fuer .allTime ist windowStart der fruehste Lauf-eigene
        // Termin (siehe Aufrufer) - ein einzelner korrupter/absurd alter
        // Timestamp schickt diese Schleife in Millionen Iterationen und haengt
        // den Hauptthread dauerhaft. Deckel bei 1560 Wochen (30 Jahre) - weit
        // mehr als jede reale Trainingshistorie, aber endlich. Behalten werden
        // die NEUESTEN Wochen (Review AN2-09).
        if let earliest = calendar.date(byAdding: .weekOfYear, value: -(maxWeeksInWindow - 1), to: upper),
           cursor < earliest {
            cursor = weekStartFor(earliest, calendar: calendar)
        }
        var weeksEmitted = 0
        while cursor <= upper, weeksEmitted < maxWeeksInWindow {
            let bucket = buckets[cursor] ?? Bucket()
            let pace = bucket.paceWeightedDistanceKm > 0
                ? (Double(bucket.paceWeightedDurationSeconds) / 60.0) / bucket.paceWeightedDistanceKm
                : nil
            result.append(CardioVolumeOverTimePoint(
                weekStart: cursor,
                runningDistanceKm: bucket.runningDistanceKm,
                runningSessionCount: bucket.runningSessionCount,
                longestRunKm: bucket.longestRunKm,
                averagePaceMinutesPerKm: pace,
                averageHeartRateBpm: nil,
                crossTrainingSessionCount: bucket.crossTrainingSessionCount,
                ambiguousCardioSessionCount: bucket.ambiguousCardioSessionCount,
                strengthSessionCount: bucket.strengthSessionCount
            ))
            weeksEmitted += 1
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    /// Safety cap for the weekly-bucketing loop in `aggregate` - see the
    /// hang-fix comment there.
    private static let maxWeeksInWindow = 1560

    private static func weekStartFor(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }
}
