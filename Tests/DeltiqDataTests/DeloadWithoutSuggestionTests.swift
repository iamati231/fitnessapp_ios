#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Review GE2-01: der Plan-Assistent schreibt keinen Gewichtsvorschlag. Deload und Senkung nach einer Pause uebergingen
/// deshalb jede Uebung, fuer die nur geloggte Gewichte vorliegen.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DeloadWithoutSuggestionTests: XCTestCase {

    private struct Scene {
        let container: ModelContainer
        let context: ModelContext
        let squat: Exercise
    }

    private func makeScene(logged weights: [Double]) throws -> Scene {
        let container = try ModelContainer(
            for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 3, repsMin: 5, repsMax: 8,
            suggestedWeight: nil, orderIndex: 0, targetRir: 2, isCompound: true, day: day)
        context.insert(squat)
        if !weights.isEmpty {
            let end = Date().addingTimeInterval(-86_400)
            let session = WorkoutSession(startTime: end.addingTimeInterval(-3600), endTime: end, isCompleted: true, day: day)
            context.insert(session)
            for (index, weight) in weights.enumerated() {
                context.insert(ExerciseLog(setIndex: index, weight: weight, reps: 6, rir: 2, exercise: squat, session: session))
            }
        }
        try context.save()
        return Scene(container: container, context: context, squat: squat)
    }

    func testADeloadStartsFromTheLastLiftedWeight() throws {
        let scene = try makeScene(logged: [55, 60])

        XCTAssertEqual(try DeloadManager.startDeload(in: scene.context), 1)
        XCTAssertEqual(scene.squat.suggestedWeight, 30)
        XCTAssertEqual(scene.squat.deloadOriginalWeight, 60)

        XCTAssertEqual(try DeloadManager.endDeload(in: scene.context), 1)
        XCTAssertEqual(scene.squat.suggestedWeight, 60)
    }

    func testTheAbsenceReductionStartsFromTheLastLiftedWeight() throws {
        let scene = try makeScene(logged: [100])
        let suite = "DeloadWithoutSuggestionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(AbsenceDeload.preview(in: scene.context, factor: 0.8).map(\.from), [100])
        XCTAssertEqual(try AbsenceDeload.apply(in: scene.context, factor: 0.8, defaults: defaults), 1)
        XCTAssertEqual(scene.squat.suggestedWeight, 80)
    }

    func testWithoutAnyWeightNothingChanges() throws {
        let scene = try makeScene(logged: [])

        XCTAssertEqual(try DeloadManager.startDeload(in: scene.context), 0)
        XCTAssertNil(scene.squat.suggestedWeight)
        XCTAssertTrue(AbsenceDeload.preview(in: scene.context, factor: 0.8).isEmpty)
    }
}
#endif
