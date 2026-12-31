import XCTest
@testable import DeltiqCore

/// Review PL1-06: ein Plan hat hoechstens einen Tag je Wochentag.
final class WeekdaySlotsTests: XCTestCase {
    func testTheFirstFreeWeekdayCountsMondayFirst() {
        XCTAssertEqual(WeekdaySlots.firstFree(taken: []), 2)
        XCTAssertEqual(WeekdaySlots.firstFree(taken: [2, 3, 4, 5, 6, 7]), 1)
        XCTAssertNil(WeekdaySlots.firstFree(taken: [1, 2, 3, 4, 5, 6, 7]))
    }

    func testOnlyCollidingNewDaysMove() {
        // Montag ist belegt: "a" rueckt auf den ersten Tag, den weder alte noch neue Tage brauchen.
        let moves = WeekdaySlots.relocated(added: [(id: "a", weekday: 2), (id: "b", weekday: 3)], keeping: [2])
        XCTAssertEqual(moves, ["a": 4])
    }

    func testNewDaysCollidingWithEachOtherAreSpreadOut() {
        let moves = WeekdaySlots.relocated(added: [(id: "a", weekday: 5), (id: "b", weekday: 5)], keeping: [])
        XCTAssertEqual(moves, ["b": 2])
    }

    func testAFullWeekKeepsTheDay() {
        let moves = WeekdaySlots.relocated(added: [(id: "a", weekday: 2)], keeping: [1, 2, 3, 4, 5, 6, 7])
        XCTAssertTrue(moves.isEmpty)
    }
}
