import XCTest

/// Review ES-04: eine zweite Loeschung in der Rueckgaengig-Frist brach den
/// Auftrag der ersten ab, ohne sie auszufuehren.
final class UndoDeletionOrderTests: XCTestCase {

    func testASecondDeletionCommitsTheOpenOne() throws {
        let screens = [
            ("Settings/GearListView.swift", "private func scheduleGearDelete", "commitGearDelete(earlier)"),
            ("Settings/ExerciseLibraryView.swift", "private func scheduleTemplateDelete", "commitTemplateDelete(earlier)"),
            ("Workout/PlansListView.swift", "private func schedulePlanDelete", "commitDeletePlans(earlier)"),
        ]
        for (file, schedule, commit) in screens {
            let source = try UISourceScan.code(of: file)
            let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: schedule, in: source), file)
            let commitRange = try XCTUnwrap(body.range(of: commit), file)
            let taskRange = try XCTUnwrap(body.range(of: "deleteTask = Task"), file)
            XCTAssertLessThan(commitRange.lowerBound, taskRange.lowerBound, file)
        }
    }
}
