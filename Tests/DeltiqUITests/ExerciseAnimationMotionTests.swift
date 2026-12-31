import XCTest

/// App-Review UI2-11: Uebungsanimationen achten "Bewegung reduzieren".
final class ExerciseAnimationMotionTests: XCTestCase {
    func testAnimationsStandStillWithReducedMotionUnlessAskedFor() throws {
        let view = try UISourceScan.code(of: "Components/ExerciseGifView.swift")
        XCTAssertTrue(view.contains("\\.accessibilityReduceMotion"))
        XCTAssertTrue(view.contains("if animated && (playsWithReducedMotion || !reduceMotion) {"))

        let sheet = try UISourceScan.code(of: "Components/ExerciseGifSheet.swift")
        XCTAssertTrue(sheet.contains("playsWithReducedMotion: true"))
    }
}
