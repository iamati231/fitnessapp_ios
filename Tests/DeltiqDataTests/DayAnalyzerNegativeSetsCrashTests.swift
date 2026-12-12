#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Audit-Fix: `DayAnalyzer.computeDurationRange` lief `0..<ex.sets` ohne
/// Clamp — ein negatives `sets` (ungeschuetztes `Int`, siehe `Exercise.swift`)
/// liess das eine Swift-Range-Precondition verletzen und abstuerzen. Fix
/// clamped analog zur Schwester-Funktion `computeForTimeDurationEstimate`.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DayAnalyzerNegativeSetsCrashTests: XCTestCase {

    func testAnalyzeDoesNotCrashOnNegativeSets() throws {
        let exercise = Exercise(name: "Back Squat", sets: -2)

        let analysis = try XCTUnwrap(DayAnalyzer.analyze(exercises: [exercise]))

        XCTAssertGreaterThanOrEqual(analysis.estimatedDurationMinutes.lowerBound, 1)
        XCTAssertGreaterThanOrEqual(
            analysis.estimatedDurationMinutes.upperBound,
            analysis.estimatedDurationMinutes.lowerBound
        )
    }
}
#endif
