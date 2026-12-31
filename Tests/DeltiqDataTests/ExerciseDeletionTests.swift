#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Review PL1-16 / PL2-20: Loeschen im Tag nimmt nicht das ausgeblendete Original mit und laesst keine Verweise ins
/// Leere.
@MainActor
final class ExerciseDeletionTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private func makeDay() throws -> (plan: TrainingPlan, day: TrainingDay) {
        let plan = TrainingPlan(name: "Test", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Tag 1", weekday: 2, type: .push, plan: plan)
        context.insert(day)
        try context.save()
        return (plan, day)
    }

    private func add(_ name: String, to day: TrainingDay, archived: Bool = false,
                     replacing original: Exercise? = nil) -> Exercise {
        let exercise = Exercise(name: name, orderIndex: 0, isArchived: archived, swappedFromOriginal: original, day: day)
        context.insert(exercise)
        return exercise
    }

    private func names() throws -> [String] {
        try context.fetch(FetchDescriptor<Exercise>()).map(\.name).sorted()
    }

    func testDeletingAReplacementKeepsTheOriginalHiddenForTheWayBack() throws {
        let (plan, day) = try makeDay()
        let bench = add("Bench Press", to: day, archived: true)
        bench.supersetId = UUID()
        let pushUp = add("Push-Up", to: day, replacing: bench)
        pushUp.orderIndex = 3
        try context.save()

        ExerciseDeletion.delete(pushUp, in: context)
        try context.save()

        XCTAssertEqual(try names(), ["Bench Press"])
        XCTAssertTrue(bench.isArchived)
        XCTAssertTrue(bench.archivedByEnvironmentChange)
        XCTAssertNil(bench.supersetId)
        XCTAssertEqual(bench.orderIndex, 3)
        XCTAssertTrue(PlanEnvironmentMigrator.hasRestorableOriginals(plan: plan, forEnvironment: .gym))
    }

    func testDeletingTheLastReplacementOfAChainKeepsTheRowsBehindIt() throws {
        let (plan, day) = try makeDay()
        let bench = add("Bench Press", to: day, archived: true)
        let dumbbell = add("Dumbbell Bench Press", to: day, archived: true, replacing: bench)
        let pushUp = add("Push-Up", to: day, replacing: dumbbell)
        try context.save()

        ExerciseDeletion.delete(pushUp, in: context)
        try context.save()

        XCTAssertEqual(try names(), ["Bench Press", "Dumbbell Bench Press"])
        XCTAssertTrue(dumbbell.archivedByEnvironmentChange)
        XCTAssertFalse(bench.archivedByEnvironmentChange)
        XCTAssertTrue(dumbbell.swappedFromOriginal === bench)
        XCTAssertTrue(PlanEnvironmentMigrator.hasRestorableOriginals(plan: plan, forEnvironment: .gym))
    }

    func testRowsPointingAtADeletedRowNoLongerPointAtIt() throws {
        let (_, day) = try makeDay()
        let curl = add("Barbell Curl", to: day)
        let todayOnly = add("Hammer Curl", to: day, archived: true, replacing: curl)
        try context.save()

        ExerciseDeletion.delete(curl, in: context)
        try context.save()

        XCTAssertEqual(try names(), ["Hammer Curl"])
        XCTAssertNil(todayOnly.swappedFromOriginal)
        XCTAssertFalse(todayOnly.archivedByEnvironmentChange)
    }
}
#endif
