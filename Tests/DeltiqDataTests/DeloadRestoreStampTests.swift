#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// `endDeload` merkt sich den Zeitpunkt. Ohne ihn fuellte `SetRow` die Saetze weiter mit dem
/// Deload-Gewicht vor (`SetWeightPrefill`).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DeloadRestoreStampTests: XCTestCase {

    func testEndDeloadRecordsWhenTheWeightWasRestored() throws {
        let container = try ModelContainer(for: Schema(AppSchema.types),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 100, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        try context.save()

        try DeloadManager.startDeload(in: context)
        XCTAssertNil(squat.deloadRestoredAt)

        let before = Date()
        try DeloadManager.endDeload(in: context)

        let restoredAt = try XCTUnwrap(squat.deloadRestoredAt)
        XCTAssertGreaterThanOrEqual(restoredAt, before)
        XCTAssertLessThanOrEqual(restoredAt, Date())
    }
}
#endif
