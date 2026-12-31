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
}
#endif
