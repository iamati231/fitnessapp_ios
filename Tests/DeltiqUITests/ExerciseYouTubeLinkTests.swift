import XCTest

/// Review ES-13: Der YouTube-Link einer eigenen Uebung war nur im Bearbeiten-Formular erreichbar.
final class ExerciseYouTubeLinkTests: XCTestCase {
    func testReadOnlyLibraryViewOffersTheLink() throws {
        let source = try UISourceScan.code(of: "Settings/ExerciseLibraryEditorSheet.swift")
        let readOnly = try XCTUnwrap(
            UISourceScan.functionBody(startingAt: "private var readOnlyContent", in: source))
        XCTAssertTrue(readOnly.contains("openURL("))
    }

    func testWorkoutCardOffersTheLink() throws {
        let source = try UISourceScan.code(of: "Workout/ExerciseCard.swift")
        XCTAssertTrue(source.contains(".customYouTubeURL"))
        XCTAssertTrue(source.contains("openURL(youTubeLink)"))
    }
}
