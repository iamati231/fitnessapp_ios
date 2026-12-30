import XCTest
@testable import DeltiqCore

final class ChartDomainStartTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 12))!
    }

    func testAFirstSessionFromTodayStillShowsAMonth() {
        let start = ChartDomainStart.allData(oldest: now.addingTimeInterval(-7_200), now: now, calendar: calendar)
        XCTAssertEqual(start, calendar.date(from: DateComponents(year: 2026, month: 2, day: 20, hour: 12)))
    }

    func testDataSpanningAWeekStartsAtTheOldestPoint() {
        let oldest = now.addingTimeInterval(-7 * 86_400)
        XCTAssertEqual(ChartDomainStart.allData(oldest: oldest, now: now, calendar: calendar), oldest)
    }
}
