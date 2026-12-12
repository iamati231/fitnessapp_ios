import XCTest

final class OnboardingFocusWiringTests: XCTestCase {
    private static func source(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // DeltiqCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // root
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    // MARK: Task 13 – OnboardingView

    func testOnboardingSuggestsFocusByProfileSex() throws {
        let src = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        XCTAssertGreaterThanOrEqual(count("TrainingFocus.suggested(for: profileSex)", in: src), 1)
    }

    func testOnboardingPlanRequestReceivesTrainingFocus() throws {
        let src = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        XCTAssertGreaterThanOrEqual(count("trainingFocus: trainingFocus", in: src), 1)
    }

    func testOnboardingResolvesPassFocusTrainingFocus() throws {
        let src = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        XCTAssertGreaterThanOrEqual(count("focus: trainingFocus", in: src), 2)
    }

    func testFinishOnboardingSetsProfileTrainingFocus() throws {
        let src = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        XCTAssertTrue(src.contains("profile.trainingFocus = trainingFocus"))
    }

    // MARK: Task 14 – ProfileEditorView

    func testProfileEditorContainsTrainingFocusPicker() throws {
        let src = try Self.source("Sources/DeltiqUI/Settings/ProfileEditorView.swift")
        XCTAssertTrue(src.contains("profile.trainingFocus"))
    }

    func testProfileMetaSnapshotContainsTrainingFocus() throws {
        let src = try Self.source("Sources/DeltiqUI/Settings/ProfileEditorView.swift")
        XCTAssertTrue(src.contains("trainingFocus: TrainingFocus"))
    }

    // MARK: Task 15 – PlanBuilderView

    func testPlanBuilderViewHasPreseededFocusParameter() throws {
        let src = try Self.source("Sources/DeltiqUI/Workout/PlanBuilderView.swift")
        XCTAssertTrue(src.contains("preseededFocus"))
    }

    func testPlanBuilderCurrentInputContainsTrainingFocus() throws {
        let src = try Self.source("Sources/DeltiqUI/Workout/PlanBuilderView.swift")
        XCTAssertTrue(src.contains("trainingFocus:"))
    }

    // MARK: Task 15 – ProgramTemplatePickerView

    func testTemplatePickerResolvesPassFocus() throws {
        let src = try Self.source("Sources/DeltiqUI/Workout/ProgramTemplatePickerView.swift")
        XCTAssertGreaterThanOrEqual(count("focus:", in: src), 3)
    }
}
