#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// "Neu rechnen" nach einem Start-Check mit gemeldeten Beschwerden nimmt die Langhantel-Grunduebungen aus dem
/// gespeicherten Plan, ein spaeterer Check ohne Meldung bringt sie zurueck.
///
/// Wie jeder `DeltiqDataTests`-Test nur auf dem CI (macOS) ausgefuehrt.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class RecalculateComplaintsTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    private let basics: Set<String> = [
        "Back Squat", "Bench Press", "Standing Overhead Press", "Barbell Bent-Over Row", "Romanian Deadlift"
    ]

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDownWithError() throws { container = nil }

    func testRecalculatingFollowsReportedComplaints() throws {
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .beginner)],
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingGoal: .strength
        )
        // Derselbe Speicherweg wie in der App (mit Vorschau und `generatorGoal`).
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: input, in: context, environment: .gym, equipmentProfile: .gymFull,
            result: PlanGenerator.generate(from: input), generatorGoal: .strength
        ))
        func names() -> Set<String> { Set(plan.days.flatMap(\.activeExercises).map(\.name)) }
        XCTAssertFalse(names().isDisjoint(with: basics), "ohne Start-Check mit Grunduebungen")

        let veryLow = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)
        try PlanGeneratorInstantiator.recalculate(
            plan, in: context, baselineBands: veryLow, baselineSafetyStatus: .flagged)
        XCTAssertTrue(names().isDisjoint(with: basics), "\(names().sorted())")
        XCTAssertFalse(names().isEmpty)
        XCTAssertEqual(plan.generatorInput?.baselineSafetyStatus, .flagged)

        // Dieselben Baender ohne Meldung: allein die Antwort entscheidet.
        try PlanGeneratorInstantiator.recalculate(plan, in: context, baselineBands: veryLow, baselineSafetyStatus: .clear)
        XCTAssertFalse(names().isDisjoint(with: basics), "\(names().sorted())")
        XCTAssertEqual(plan.generatorInput?.baselineSafetyStatus, .clear)
    }
}
#endif
