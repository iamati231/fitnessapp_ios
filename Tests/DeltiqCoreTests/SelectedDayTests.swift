import XCTest
@testable import DeltiqCore

/// Review AN1-01: blieb die App ueber Nacht auf dem Ernaehrungs-Tab, buchte "+" auf gestern.
final class SelectedDayTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    func testSelectionOnTodayMovesToTheNewDay() {
        // Abends eingetragen, am naechsten Morgen zurueck in die App.
        XCTAssertEqual(
            SelectedDay.followingToday(date(1, 20), lastSeen: date(1, 21), now: date(2, 8), calendar: calendar),
            date(2, 8))
    }

    func testDeliberatelyChosenOtherDayStays() {
        XCTAssertEqual(
            SelectedDay.followingToday(date(1, 9), lastSeen: date(5, 20), now: date(6, 8), calendar: calendar),
            date(1, 9))
    }

    func testSameDayKeepsTheSelection() {
        XCTAssertEqual(
            SelectedDay.followingToday(date(1, 8), lastSeen: date(1, 8), now: date(1, 13), calendar: calendar),
            date(1, 8))
    }

    func testAddingUsesTheCurrentClockTimeOnTheChosenDay() {
        XCTAssertEqual(SelectedDay.moment(on: date(1, 8), at: date(1, 13, 5), calendar: calendar), date(1, 13, 5))
        XCTAssertEqual(SelectedDay.moment(on: date(1, 21), at: date(3, 7, 30), calendar: calendar), date(1, 7, 30))
    }
}
