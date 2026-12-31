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

    /// Review AN2-09: der Deckel schneidet die alten Wochen ab, nie die neuesten.
    func testTheCapKeepsTheNewestWeeks() {
        let points = VolumeOverTimeAggregator.aggregate(
            logs: [(date: date(2024, 6, 3), weightKg: 100, reps: 5, isCardio: false, isTimeBased: false)],
            windowStart: .distantPast, now: date(2024, 6, 3)
        )
        XCTAssertEqual(points.count, 1560)
        XCTAssertEqual(points.last?.volumeKg, 500)
    }

    /// Review AN2-02: der erste Balken enthaelt die ganze Woche des Fensterbeginns.
    func testTheFirstBarCountsItsWholeWeek() {
        var calendar = Calendar(identifier: .iso8601)   // Montag als Wochenbeginn
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let points = VolumeOverTimeAggregator.aggregate(
            logs: [(date: date(2024, 5, 12), weightKg: 100, reps: 10, isCardio: false, isTimeBased: false),
                   (date: date(2024, 5, 13), weightKg: 100, reps: 5, isCardio: false, isTimeBased: false)],
            windowStart: date(2024, 5, 16), now: date(2024, 6, 13), calendar: calendar
        )
        XCTAssertEqual(points.first?.weekStart, date(2024, 5, 13))
        XCTAssertEqual(points.first?.volumeKg, 500)
        XCTAssertEqual(points.reduce(0) { $0 + $1.volumeKg }, 500, "der Sonntag davor gehoert nicht dazu")
    }
}
