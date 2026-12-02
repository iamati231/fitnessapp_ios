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
        // points (0,100) (1,125) (2,150): xMean=1, yMean=125, raw slope=+25/week,
        // clamped to +10. projectedX = last x (2) + weeksAhead (3) = 5, so
        // projected = yMean + slope*(projectedX - xMean) = 125 + 10*(5-1) = 165.
        // Unclamped would be 125 + 25*4 = 225.
        let points: [(date: Date, value: Double)] = [
            (week(0), 100), (week(1), 125), (week(2), 150)
        ]
        let projected = LinearTrendProjector.project(
            points: points, weeksAhead: 3, minSpanWeeks: 0, slopeClampPerWeek: 10, sanityRange: 0...1000
        )
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!, 165, accuracy: 1e-9)
    }

    func testProjectClampsNegativeRawSlopeBeforeProjecting() {
        // points (0,100) (1,75) (2,50): xMean=1, yMean=75, raw slope=-25/week,
        // clamped to -10. projectedX = 2 + 3 = 5, so
        // projected = 75 + (-10)*(5-1) = 35. Unclamped would be 75 + (-25)*4 = -25.
        let points: [(date: Date, value: Double)] = [
            (week(0), 100), (week(1), 75), (week(2), 50)
        ]
        let projected = LinearTrendProjector.project(
            points: points, weeksAhead: 3, minSpanWeeks: 0, slopeClampPerWeek: 10, sanityRange: 0...1000
        )
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!, 35, accuracy: 1e-9)
    }

    func testProjectLeavesSlopeUnchangedWhenBelowClamp() {
        // points (0,100) (1,105) (2,110): xMean=1, yMean=105, raw slope=+5/week,
        // below the clamp of 20 -> untouched. projectedX = 2 + 3 = 5, so
        // projected = 105 + 5*(5-1) = 125.
        let points: [(date: Date, value: Double)] = [
            (week(0), 100), (week(1), 105), (week(2), 110)
        ]
        let projected = LinearTrendProjector.project(
            points: points, weeksAhead: 3, minSpanWeeks: 0, slopeClampPerWeek: 20, sanityRange: 0...1000
        )
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!, 125, accuracy: 1e-9)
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
