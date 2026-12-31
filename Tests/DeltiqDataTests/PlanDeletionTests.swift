#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Review PL1-26: die Loeschfolge der Plan-Liste selbst, nicht eine nachgespielte Kopie.
@MainActor
final class PlanDeletionTests: XCTestCase {
    func testDeletingAnActivePlanSurvivesARealStoreRestart() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("plan-deletion-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }
        }

        do {
            let container = try ModelContainer(
                for: Schema(AppSchema.types), configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let plan = TrainingPlan(name: "Full Body 3x", programType: "custom", isActive: true)
            context.insert(plan)
            let day = TrainingDay(name: "Ganzkoerper", weekday: 2, type: .fullBody, plan: plan)
            context.insert(day)
            context.insert(WorkoutSession(isCompleted: true, day: day))
            context.insert(TrainingPlan(name: "Home Gym Hero", programType: "custom"))
            try context.save()

            try PlanDeletion.delete([plan], in: context)
        }

        let reopened = try ModelContainer(
            for: Schema(AppSchema.types), configurations: ModelConfiguration(url: storeURL)
        )
        let plans = try reopened.mainContext.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(plans.map(\.name), ["Home Gym Hero"])
        let sessions = try reopened.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(sessions.count, 1, "das Training bleibt im Verlauf")
        XCTAssertNil(sessions.first?.day)
    }

    /// Review PL1-03/PL1-17: die Sperre fuer Loeschen und Ortswechsel.
    func testAPlanIsBusyWhileOneOfItsDaysHasAnOpenSession() throws {
        let container = try ModelContainer(
            for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let plan = TrainingPlan(name: "Full Body 3x", programType: "custom")
        context.insert(plan)
        let monday = TrainingDay(name: "A", weekday: 2, type: .fullBody, plan: plan)
        let friday = TrainingDay(name: "B", weekday: 6, type: .fullBody, plan: plan)
        context.insert(monday)
        context.insert(friday)
        context.insert(WorkoutSession(isCompleted: true, day: monday))
        try context.save()
        XCTAssertFalse(plan.hasOpenSession)

        context.insert(WorkoutSession(day: friday))
        try context.save()
        XCTAssertFalse(monday.hasOpenSession)
        XCTAssertTrue(friday.hasOpenSession)
        XCTAssertTrue(plan.hasOpenSession)
    }
}
#endif
