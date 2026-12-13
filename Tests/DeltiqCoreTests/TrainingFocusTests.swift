import XCTest
@testable import DeltiqCore

final class TrainingFocusTests: XCTestCase {

    func testSuggestedForFemaleIsLowerBody() {
        XCTAssertEqual(TrainingFocus.suggested(for: .female), .lowerBody)
    }

    func testSuggestedForMaleIsUpperBody() {
        XCTAssertEqual(TrainingFocus.suggested(for: .male), .upperBody)
    }

    func testBalancedRegionIsNil() {
        XCTAssertNil(TrainingFocus.balanced.region)
    }

    func testLowerBodyRegionIsLower() {
        XCTAssertEqual(TrainingFocus.lowerBody.region, .lower)
    }

    func testUpperBodyRegionIsUpper() {
        XCTAssertEqual(TrainingFocus.upperBody.region, .upper)
    }

    func testBalancedFocusMusclesIsEmpty() {
        XCTAssertTrue(TrainingFocus.balanced.focusMuscles.isEmpty)
    }

    func testLowerBodyFocusMusclesLieInLowerRegion() {
        let muscles = TrainingFocus.lowerBody.focusMuscles
        XCTAssertFalse(muscles.isEmpty)
        for muscle in muscles {
            XCTAssertEqual(MuscleRegion(muscle), .lower,
                           "\(muscle) liegt nicht in der unteren Region")
        }
    }

    func testUpperBodyFocusMusclesLieInUpperRegion() {
        let muscles = TrainingFocus.upperBody.focusMuscles
        XCTAssertFalse(muscles.isEmpty)
        for muscle in muscles {
            XCTAssertEqual(MuscleRegion(muscle), .upper,
                           "\(muscle) liegt nicht in der oberen Region")
        }
    }

    func testRawValuesAreStable() {
        XCTAssertEqual(TrainingFocus.balanced.rawValue, "balanced")
        XCTAssertEqual(TrainingFocus.lowerBody.rawValue, "lowerBody")
        XCTAssertEqual(TrainingFocus.upperBody.rawValue, "upperBody")
    }

    // Einzige Stelle innerhalb Programs, die BodyFormulaProfile liest (S1).
    func testBodyFormulaProfileUsedOnlyInTrainingFocusWithinPrograms() throws {
        let programsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqCore/Programs")
        let files = try FileManager.default.contentsOfDirectory(
            at: programsDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        let violators = try files.filter { url in
            let content = try String(contentsOf: url)
            return content.contains("BodyFormulaProfile") &&
                   url.lastPathComponent != "TrainingFocus.swift"
        }
        XCTAssertTrue(violators.isEmpty,
            "BodyFormulaProfile in Programs nur in TrainingFocus.swift erlaubt (S1). Verstoss: \(violators.map(\.lastPathComponent))")
    }
}
