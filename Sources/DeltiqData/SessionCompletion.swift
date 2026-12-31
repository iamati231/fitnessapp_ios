#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Closes an open workout: timing, totals, gear kilometres, records and progression, then saves. The finish button
/// and "save and start new" both use it, so they leave the same workout behind (Review TR3-04). A failed save takes
/// every change back, so a second try does not book kilometres or records twice (Review TR2-09).
/// Health export stays with the caller: a Health entry cannot be taken back.
@available(iOS 17.0, macOS 14.0, *)
public enum SessionCompletion {

    /// - Parameters:
    ///   - pausedSeconds: declared pauses of a timed workout; they only count against a measured duration.
    ///   - exerciseCount: `nil` keeps the stored number.
    ///   - gear: books the cardio kilometres of the workout onto it.
    ///   - save: only tests replace it.
    @discardableResult
    public static func complete(
        _ session: WorkoutSession,
        endingAt end: Date,
        pausedSeconds: TimeInterval = 0,
        exerciseCount: Int? = nil,
        sessionFeeling: Int? = nil,
        gear: Gear? = nil,
        in context: ModelContext,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) throws -> [PersonalRecord] {
        // No `context.rollback()`: it would also drop pending changes made elsewhere in the shared context.
        let priorStartTime = session.startTime
        let priorEndTime = session.endTime
        let priorDurationMinutes = session.durationMinutes
        let priorTotalSets = session.totalSets
        let priorTotalVolumeKg = session.totalVolumeKg
        let priorExerciseCount = session.exerciseCount
        let priorSessionFeeling = session.sessionFeeling
        let priorSessionGear = session.gear
        let priorGearKm = gear?.currentDistanceKm
        let priorSuggestedWeights = (session.liveDay?.activeExercises ?? []).map { ($0, $0.suggestedWeight) }
        let priorInsertedIDs = Set(context.insertedModelsArray.map(\.persistentModelID))

        // Ende und Dauer: live = Wanduhr; nachgetragen = eingetragene Cardio-Zeit bzw. Schaetzung aus den Saetzen.
        let estimate = session.finalizeTiming(endingAt: end)
        if estimate.basis == .measured && pausedSeconds > 0 {
            session.durationMinutes = max(0, Int((Double(estimate.seconds) - pausedSeconds) / 60))
        }
        session.recomputeTotals(exerciseCount: exerciseCount)
        if let sessionFeeling {
            // Vor der Progression: "sehr schwer" verbietet dort jede Steigerung.
            session.sessionFeeling = sessionFeeling
        }
        if let gear {
            session.gear = gear
            GearOdometer.book(deltaKm: GearOdometer.distanceKm(of: session), to: gear)
        }
        session.isCompleted = true
        let records = PersonalRecordSync.recordPRs(for: session, in: context)
        ProgressionApplicator.apply(to: session, in: context)

        do {
            try save(context)
        } catch {
            session.startTime = priorStartTime
            session.endTime = priorEndTime
            session.durationMinutes = priorDurationMinutes
            session.totalSets = priorTotalSets
            session.totalVolumeKg = priorTotalVolumeKg
            session.exerciseCount = priorExerciseCount
            session.sessionFeeling = priorSessionFeeling
            session.gear = priorSessionGear
            if let gear, let priorGearKm {
                gear.currentDistanceKm = priorGearKm
            }
            session.isCompleted = false
            for (exercise, weight) in priorSuggestedWeights {
                exercise.suggestedWeight = weight
            }
            for inserted in context.insertedModelsArray where !priorInsertedIDs.contains(inserted.persistentModelID) {
                context.delete(inserted)
            }
            throw error
        }
        return records
    }

    /// The same for the timed formats (AMRAP, EMOM, For Time, Circuit, intervals): wall-clock duration without the
    /// pauses and their own record, no progression. The caller sets the result of the format first. A failed save
    /// takes the completion and the record back, so a second try does not store the record twice (Review TR3-07).
    @discardableResult
    public static func completeTimed(
        _ session: WorkoutSession,
        endingAt end: Date,
        pausedSeconds: TimeInterval,
        exerciseCount: Int,
        in context: ModelContext,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) throws -> PersonalRecord? {
        let priorEndTime = session.endTime
        let priorDurationMinutes = session.durationMinutes
        let priorExerciseCount = session.exerciseCount
        let priorIsCompleted = session.isCompleted
        let priorInsertedIDs = Set(context.insertedModelsArray.map(\.persistentModelID))

        session.endTime = end
        session.durationMinutes = max(0, Int(max(0, end.timeIntervalSince(session.startTime) - pausedSeconds) / 60))
        session.exerciseCount = exerciseCount
        session.isCompleted = true
        let record = PersonalRecordSync.recordTimedFormatPR(for: session, in: context)

        do {
            try save(context)
        } catch {
            session.endTime = priorEndTime
            session.durationMinutes = priorDurationMinutes
            session.exerciseCount = priorExerciseCount
            session.isCompleted = priorIsCompleted
            for inserted in context.insertedModelsArray where !priorInsertedIDs.contains(inserted.persistentModelID) {
                context.delete(inserted)
            }
            throw error
        }
        return record
    }
}
#endif
