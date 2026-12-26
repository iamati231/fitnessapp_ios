#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Audit S1-01: `liveDay` findet den Tag ueber die lebenden Tage, ohne die gespeicherte Referenz
/// anzufassen. Eine echt verwaiste Zeile (Build <= 164) laesst sich hier nicht erzeugen.
@MainActor
final class WorkoutSessionLiveDayTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    func testASavedSessionWithoutSnapshotFindsItsDayWithAndWithoutAPlan() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "Push A", programType: "custom", isActive: true)
        context.insert(plan)
        let planDay = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
        context.insert(planDay)
        let freeDay = TrainingDay(name: "Spontanes Workout", weekday: 2, type: .custom)
        context.insert(freeDay)
        let planned = WorkoutSession(startTime: Date(), endTime: Date(), day: planDay)
        let free = WorkoutSession(startTime: Date(), endTime: Date(), isAdHoc: true, day: freeDay)
        context.insert(planned)
        context.insert(free)
        try context.save()

        XCTAssertNil(planned.contentSnapshotJSON)
        XCTAssertEqual(planned.liveDay?.persistentModelID, planDay.persistentModelID)
        XCTAssertEqual(free.liveDay?.persistentModelID, freeDay.persistentModelID)
    }

    func testAnUnsavedSessionKeepsItsDay() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = TrainingDay(name: "Push A", weekday: 2, type: .chest)
        context.insert(day)
        let session = WorkoutSession(startTime: Date(), endTime: Date(), day: day)
        context.insert(session)

        XCTAssertEqual(session.liveDay?.name, "Push A")
    }

    func testThereIsNoLiveDayOnceTheDayIsDeleted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = TrainingDay(name: "Push A", weekday: 2, type: .chest)
        context.insert(day)
        let session = WorkoutSession(startTime: Date(), endTime: Date(), day: day)
        context.insert(session)
        try context.save()

        context.delete(day)
        try context.save()

        XCTAssertNil(session.liveDay)
    }

    /// Der Start-Backfill geht jetzt von den Tagen aus, muss aber weiter dasselbe tun.
    func testTheBackfillStillLocalizesAnOldSpontaneousDay() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = TrainingDay(name: "Spontanes Training", weekday: 2, type: .custom)
        context.insert(day)
        let session = WorkoutSession(
            startTime: Date(), endTime: Date(), isAdHoc: true, dayName: "Spontanes Training", day: day
        )
        context.insert(session)
        try context.save()

        XCTAssertEqual(LibrarySeeder.backfillAdHocDayLocalizationIfNeeded(in: context), 1)

        XCTAssertEqual(day.localizationKey, "session.adHoc.dayName")
        XCTAssertNil(session.dayName)
        XCTAssertEqual(LibrarySeeder.backfillAdHocDayLocalizationIfNeeded(in: context), 0)
    }
}
#endif
