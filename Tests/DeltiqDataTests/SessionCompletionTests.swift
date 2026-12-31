#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Review TR3-04/TR2-09: der Abschluss fuer "Workout beenden" und "Speichern & neu starten".
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class SessionCompletionTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private var context: ModelContext { container.mainContext }
    private let start = Date(timeIntervalSince1970: 1_760_000_000)

    private struct SaveFailed: Error {}

    /// Eine abgeschlossene Einheit mit 80 kg und eine offene mit 90 kg und 5 km Lauf, dazu ein Schuh mit 100 km.
    private func scene() throws -> (open: WorkoutSession, gear: Gear) {
        let bench = Exercise(name: "Bankdruecken")
        context.insert(bench)
        let earlier = WorkoutSession(
            startTime: start.addingTimeInterval(-7 * 86_400), endTime: start.addingTimeInterval(-7 * 86_400),
            durationMinutes: 30, exerciseCount: 1, totalSets: 1, totalVolumeKg: 400, isCompleted: true, dayName: "Test"
        )
        context.insert(earlier)
        context.insert(ExerciseLog(date: earlier.startTime, setIndex: 0, weight: 80, reps: 5, rir: 2,
                                   exercise: bench, session: earlier))
        let open = WorkoutSession(
            startTime: start, endTime: start, durationMinutes: 0, exerciseCount: 2, totalSets: 0, totalVolumeKg: 0,
            isCompleted: false, dayName: "Test"
        )
        context.insert(open)
        context.insert(ExerciseLog(date: start, setIndex: 0, weight: 90, reps: 5, rir: 2, exercise: bench, session: open))
        let run = ExerciseLog(date: start, setIndex: 0, weight: 0, reps: 0, rir: 0, session: open,
                              distanceKm: 5, durationSeconds: 1800)
        run.exerciseNameSnapshot = "Outdoor Run"
        run.exerciseIsCardioSnapshot = true
        context.insert(run)
        let gear = Gear(name: "Schuh", type: .shoe, currentDistanceKm: 100)
        context.insert(gear)
        try context.save()
        return (open, gear)
    }

    func testCompletingBooksGearAndRecordsAndAggregates() throws {
        let (open, gear) = try scene()

        let records = try SessionCompletion.complete(
            open, endingAt: start.addingTimeInterval(3600), sessionFeeling: 3, gear: gear, in: context
        )

        XCTAssertTrue(open.isCompleted)
        XCTAssertEqual(open.totalSets, 2)
        XCTAssertEqual(open.durationMinutes, 60)
        XCTAssertEqual(open.sessionFeeling, 3)
        XCTAssertEqual(open.exerciseCount, 2, "ohne Angabe bleibt die Zahl")
        XCTAssertEqual(gear.currentDistanceKm, 105, accuracy: 0.001)
        XCTAssertTrue(records.contains { $0.kind == .heaviestWeight && $0.newValue == 90 })
        XCTAssertFalse(try context.fetch(FetchDescriptor<PersonalRecordEntry>()).isEmpty)
    }

    func testDeclaredPausesCountAgainstTheMeasuredDuration() throws {
        let (open, _) = try scene()

        try SessionCompletion.complete(
            open, endingAt: start.addingTimeInterval(3600), pausedSeconds: 600, in: context
        )

        XCTAssertEqual(open.durationMinutes, 50)
    }

    func testAFailedSaveTakesEverythingBack() throws {
        let (open, gear) = try scene()

        XCTAssertThrowsError(try SessionCompletion.complete(
            open, endingAt: start.addingTimeInterval(3600), exerciseCount: 9, sessionFeeling: 3, gear: gear,
            in: context, save: { _ in throw SaveFailed() }
        ))

        XCTAssertFalse(open.isCompleted)
        XCTAssertEqual(open.startTime, start)
        XCTAssertEqual(open.endTime, start)
        XCTAssertEqual(open.durationMinutes, 0)
        XCTAssertEqual(open.totalSets, 0)
        XCTAssertEqual(open.exerciseCount, 2)
        XCTAssertNil(open.sessionFeeling)
        XCTAssertNil(open.gear)
        XCTAssertEqual(gear.currentDistanceKm, 100, accuracy: 0.001, "sonst buchte der naechste Versuch doppelt")
        XCTAssertTrue(try context.fetch(FetchDescriptor<PersonalRecordEntry>()).isEmpty)
    }

    /// Review TR3-07: a failed save of a timed workout left it completed with its record, and the second try stored the
    /// record again.
    func testAFailedSaveOfATimedWorkoutTakesTheRecordBack() throws {
        let earlier = WorkoutSession(
            startTime: start.addingTimeInterval(-7 * 86_400), endTime: start.addingTimeInterval(-7 * 86_400),
            durationMinutes: 20, exerciseCount: 3, isCompleted: true, dayName: "Cindy",
            timeFormatSnapshot: .amrap, roundsCompleted: 12
        )
        context.insert(earlier)
        let open = WorkoutSession(
            startTime: start, endTime: start, durationMinutes: 0, exerciseCount: 0, isCompleted: false,
            dayName: "Cindy", timeFormatSnapshot: .amrap, roundsCompleted: 15
        )
        context.insert(open)
        try context.save()

        XCTAssertThrowsError(try SessionCompletion.completeTimed(
            open, endingAt: start.addingTimeInterval(1500), pausedSeconds: 300, exerciseCount: 3,
            in: context, save: { _ in throw SaveFailed() }
        ))

        XCTAssertFalse(open.isCompleted)
        XCTAssertEqual(open.endTime, start)
        XCTAssertEqual(open.durationMinutes, 0)
        XCTAssertEqual(open.exerciseCount, 0)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PersonalRecordEntry>()).isEmpty)

        let record = try SessionCompletion.completeTimed(
            open, endingAt: start.addingTimeInterval(1500), pausedSeconds: 300, exerciseCount: 3, in: context
        )

        XCTAssertEqual(record?.kind, .mostRounds)
        XCTAssertTrue(open.isCompleted)
        XCTAssertEqual(open.durationMinutes, 20)
        XCTAssertEqual(open.exerciseCount, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PersonalRecordEntry>()).count, 1)
    }
}
#endif
