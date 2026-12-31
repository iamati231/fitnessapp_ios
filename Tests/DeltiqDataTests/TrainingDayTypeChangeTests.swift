#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Audit S7-02: ein zum Trainingstag gemachter Ruhetag heisst wie ein neuer Tag.
@MainActor
final class TrainingDayTypeChangeTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    func testConvertingARestDayGivesItTheNextFreeDayName() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "Plan", programType: "custom", isActive: true)
        context.insert(plan)
        context.insert(TrainingDay(name: "Tag 1", weekday: 2, type: .chest, plan: plan))
        let fromTemplate = TrainingDay(
            name: "Ruhetag", weekday: 3, type: .rest, plan: plan, localizationKey: "day.restDay.title"
        )
        context.insert(fromTemplate)
        let own = TrainingDay(name: "Ruhetag", weekday: 4, type: .rest, plan: plan)
        context.insert(own)
        try context.save()

        fromTemplate.changeType(to: .chest)
        own.changeType(to: .custom)

        XCTAssertEqual(fromTemplate.name, "Tag 2")
        XCTAssertEqual(fromTemplate.localizationKey, "planEditor.day.numbered#2")
        XCTAssertEqual(own.name, "Tag 3")
    }

    func testATrainingDayKeepsItsNameThroughATypeChange() throws {
        let container = try makeContainer()
        let day = TrainingDay(name: "Push", weekday: 2, type: .chest)
        container.mainContext.insert(day)

        day.changeType(to: .rest)
        day.changeType(to: .chest)

        XCTAssertEqual(day.name, "Push")
    }
}
#endif
