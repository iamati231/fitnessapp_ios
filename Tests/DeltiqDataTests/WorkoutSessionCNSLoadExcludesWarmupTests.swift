#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Audit-Fix: `totalSessionCNSLoad`/`totalSessionMuscleDamage` reduzierten
/// bisher ueber das rohe `logs`-Array statt `workingSetLogs` — Warmup-/
/// Cooldown-Saetze und nie ausgefuellte Platzhalter-Zeilen blaehten damit
/// `isCNSOverloaded` auf (dieselbe Luecke wie Modul-9-Audit #90/#106).
@available(iOS 17.0, macOS 14.0, *)
final class WorkoutSessionCNSLoadExcludesWarmupTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: config)
        return ModelContext(container)
    }

    func testCNSLoadAndMuscleDamageExcludeWarmupAndPlaceholderLogs() throws {
        let context = try makeContext()

        let working = Exercise(name: "Back Squat", role: .workingSet)
        let warmup = Exercise(name: "Back Squat", role: .warmup)
        context.insert(working)
        context.insert(warmup)

        let session = WorkoutSession(durationMinutes: 45, isCompleted: true, dayName: "Test")
        context.insert(session)

        let workingLog = ExerciseLog(setIndex: 0, weight: 100, reps: 5, rir: 2, exercise: working, session: session)
        let warmupLog = ExerciseLog(setIndex: 0, weight: 150, reps: 5, rir: 4, exercise: warmup, session: session)
        let placeholder = ExerciseLog(setIndex: 1, weight: 0, reps: 0, rir: 0, exercise: working, session: session)
        context.insert(workingLog)
        context.insert(warmupLog)
        context.insert(placeholder)
        try context.save()

        XCTAssertEqual(session.totalSessionCNSLoad, workingLog.cnsFatigueScore, accuracy: 0.0001,
                      "a heavy warmup set and an empty placeholder must not inflate the CNS load")
        XCTAssertEqual(session.totalSessionMuscleDamage, workingLog.localMuscleDamageScore, accuracy: 0.0001,
                      "a heavy warmup set and an empty placeholder must not inflate the muscle damage")
    }
}
#endif
