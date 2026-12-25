#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData

/// Audit S5-02: Verwerfen muss die Saetze mitnehmen, `WorkoutSession.logs` ist `.nullify`.
@MainActor
final class WorkoutSessionDeleteWithLogsTests: XCTestCase {
    func testDiscardingASessionRemovesItsLogsAndNoOthers() throws {
        let container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let finished = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 0), endTime: Date(timeIntervalSince1970: 600),
            durationMinutes: 10, exerciseCount: 1, isCompleted: true
        )
        let open = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_000), endTime: Date(timeIntervalSince1970: 1_000),
            durationMinutes: 0, exerciseCount: 1, isCompleted: false
        )
        context.insert(finished)
        context.insert(open)
        context.insert(ExerciseLog(setIndex: 0, weight: 100, reps: 5, rir: 1, session: finished))
        context.insert(ExerciseLog(setIndex: 0, weight: 200, reps: 1, rir: 0, session: open))
        context.insert(ExerciseLog(setIndex: 1, weight: 200, reps: 1, rir: 0, session: open))
        try context.save()

        open.deleteWithLogs(in: context)
        try context.save()

        XCTAssertEqual(try context.fetch(FetchDescriptor<ExerciseLog>()).map(\.weight), [100])
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutSession>()).count, 1)
    }
}
#endif
