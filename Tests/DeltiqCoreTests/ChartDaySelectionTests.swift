import XCTest
@testable import DeltiqCore

final class ChartDaySelectionTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func day(_ number: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: number, hour: hour))!
    }

    func testNearestDateIgnoresDatesOutsideTheVisibleRange() {
        let found = ChartDaySelection.nearestDate(
            to: day(2), in: [day(1), day(9), day(20)], within: day(5)...day(25))
        XCTAssertEqual(found, day(9))
    }

    func testNearestDateIsNilWithoutDataInTheRange() {
        XCTAssertNil(ChartDaySelection.nearestDate(to: day(2), in: [day(1)], within: day(5)...day(25)))
    }

    func testLineWithoutAValueOnThatDayIsLeftOut() {
        XCTAssertNil(ChartDaySelection.index(onSameDayAs: day(9), in: [day(8), day(10)], calendar: calendar))
    }

    func testSameDayPicksTheClosestTime() {
        let dates = [day(9, hour: 7), day(10), day(9, hour: 18)]
        XCTAssertEqual(ChartDaySelection.index(onSameDayAs: day(9, hour: 19), in: dates, calendar: calendar), 2)
    }

    /// Der Wochenpunkt steht in der Mitte seiner Woche: Ein Tipp rechts daneben
    /// gehoert noch zu dieser Woche, obwohl der naechste Wochenanfang naeher ist.
    func testATapRightOfAWeeksPointStillPicksThatWeek() {
        let weeks = [day(2, hour: 0), day(9, hour: 0)]
        let tap = day(6)
        let picked = weeks.min {
            ChartDaySelection.distanceToMidWeek(from: $0, to: tap) < ChartDaySelection.distanceToMidWeek(from: $1, to: tap)
        }
        XCTAssertEqual(picked, weeks[0])
    }
}
