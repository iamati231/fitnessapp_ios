import XCTest
@testable import DeltiqCore

/// Audit-Fund (2026-12-01): `LinearTrendProjector` is the regression math shared by
/// `OneRMForecaster.projectOneRM` and `BodyCalculations.projectWeightTrend` — this file
/// covers the shared function directly, in particular the slope clamp that
/// `projectWeightTrend` was previously missing (see `BodyCalculationsTests`'s
/// `testProjectWeightTrendClampsSlopeAtPlausibleWeeklyRate` for that call-site-level proof).
final class LinearTrendProjectorTests: XCTestCase {

    private func day(_ offsetDays: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(offsetDays) * 24 * 3600)
    }

    private func week(_ offsetWeeks: Int) -> Date {
        day(offsetWeeks * 7)
    }

    // MARK: Slope clamp — the actual bug this extraction fixes

    func testProjectClampsRawSlopeAboveClampBeforeProjecting() {
        // +25/week raw slope, clamped to +10: 110 + 10*(3-1) = 130. Unclamped would be 160.
        let points: [(date: Date, value: Double)] = [
            (week(0), 100), (week(1), 125), (week(2), 150)
        ]
        let projected = LinearTrendProjector.project(
            points: points, weeksAhead: 3, minSpanWeeks: 0, slopeClampPerWeek: 10, sanityRange: 0...1000
        )
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!, 130, accuracy: 1e-9)
    }

    func testProjectClampsNegativeRawSlopeBeforeProjecting() {
        // -25/week raw slope, clamped to -10: 50 + (-10)*(3-1) = 30. Unclamped would be -30.
        let points: [(date: Date, value: Double)] = [
            (week(0), 100), (week(1), 75), (week(2), 50)
        ]
        let projected = LinearTrendProjector.project(
            points: points, weeksAhead: 3, minSpanWeeks: 0, slopeClampPerWeek: 10, sanityRange: 0...1000
        )
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!, 30, accuracy: 1e-9)
    }

    func testProjectLeavesSlopeUnchangedWhenBelowClamp() {
        // +5/week raw slope, clamp is 20 -> untouched: 110 + 5*(3-1) = 120.
        let points: [(date: Date, value: Double)] = [
            (week(0), 100), (week(1), 105), (week(2), 110)
        ]
        let projected = LinearTrendProjector.project(
            points: points, weeksAhead: 3, minSpanWeeks: 0, slopeClampPerWeek: 20, sanityRange: 0...1000
        )
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!, 120, accuracy: 1e-9)
    }

    // MARK: Other guards

    func testProjectReturnsNilForFewerThanThreePoints() {
        let points: [(date: Date, value: Double)] = [(week(0), 100), (week(1), 105)]
        XCTAssertNil(LinearTrendProjector.project(
            points: points, weeksAhead: 4, minSpanWeeks: 0, slopeClampPerWeek: 20, sanityRange: 0...1000
        ))
    }

    func testProjectReturnsNilWhenSpanBelowMinimum() {
        let points: [(date: Date, value: Double)] = [(week(0), 100), (week(1), 105), (week(2), 110)]
        XCTAssertNil(LinearTrendProjector.project(
            points: points, weeksAhead: 4, minSpanWeeks: 10, slopeClampPerWeek: 20, sanityRange: 0...1000
        ))
    }

    func testProjectReturnsNilForDegenerateZeroVarianceDates() {
        let sameDate = week(0)
        let points: [(date: Date, value: Double)] = [(sameDate, 100), (sameDate, 101), (sameDate, 102)]
        XCTAssertNil(LinearTrendProjector.project(
            points: points, weeksAhead: 4, minSpanWeeks: 0, slopeClampPerWeek: 20, sanityRange: 0...1000
        ))
    }

    func testProjectReturnsNilWhenProjectionFallsOutsideSanityRange() {
        let points: [(date: Date, value: Double)] = [(week(0), 100), (week(1), 105), (week(2), 110)]
        XCTAssertNil(LinearTrendProjector.project(
            points: points, weeksAhead: 4, minSpanWeeks: 0, slopeClampPerWeek: 20, sanityRange: 0...109
        ))
    }
}
