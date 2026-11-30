import XCTest
@testable import DeltiqCore

final class VolumeOverTimeAggregatorTests: XCTestCase {

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    func testGapWeeksGetAZeroedEntry() {
        let week1 = date(2026, 1, 5)
        let week3 = date(2026, 1, 19)
        let points = VolumeOverTimeAggregator.aggregate(
            logs: [(date: week1, weightKg: 100, reps: 5, isCardio: false, isTimeBased: false)],
            windowStart: week1, now: week3
        )
        XCTAssertEqual(points.count, 3, "3 Wochen im Fenster, auch die leere mittlere Woche")
        XCTAssertEqual(points[1].volumeKg, 0)
    }

    // MARK: - Hang-Fix: a corrupted/ancient windowStart must not hang aggregate

    /// Bug-Fund: der gleiche Schleifen-Deckel-Fund wie in
    /// MuscleGroupProgressCalculator.weeklyPoints und
    /// CardioVolumeOverTimeAggregator.aggregate - ein einzelner korrupter/
    /// absurd alter `windowStart` schickte die Wochen-Schleife vorher in
    /// Millionen Iterationen und haengte den Hauptthread dauerhaft.
    func testCorruptedAncientWindowStartDoesNotHangAggregate() {
        let now = date(2024, 6, 10)
        let points = VolumeOverTimeAggregator.aggregate(
            logs: [(date: date(2024, 6, 3), weightKg: 100, reps: 5, isCardio: false, isTimeBased: false)],
            windowStart: .distantPast, now: now
        )
        XCTAssertLessThanOrEqual(points.count, 1560, "aggregate must cap its week count instead of hanging")
    }
}
