import XCTest
@testable import DeltiqCore

/// Review DA-07: der Essensplan haengt am Tagesbeginn der Zeitzone, in der er
/// angelegt wurde, und war nach einem Zeitzonenwechsel nicht mehr zu finden.
final class PlanDayTests: XCTestCase {

    private func zone(_ name: String) -> TimeZone {
        TimeZone(identifier: name)!
    }

    private func midnight(_ day: Int, month: Int = 6, in name: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone(name)
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    func testAPlanKeepsItsDayAfterTravelling() {
        let journeys = [
            ("Europe/Berlin", "Europe/Istanbul"),
            ("Europe/Berlin", "America/New_York"),
            ("America/Los_Angeles", "Asia/Tokyo"),
            ("Asia/Tokyo", "America/Los_Angeles"),
            ("Pacific/Auckland", "Europe/Berlin"),
        ]
        for (from, to) in journeys {
            XCTAssertEqual(PlanDay.key(midnight(10, in: from), timeZone: zone(to)), 20260610, "\(from) -> \(to)")
        }
        // Neuseeland im Sommer: UTC+13.
        XCTAssertEqual(PlanDay.key(midnight(10, month: 1, in: "Pacific/Auckland"),
                                   timeZone: zone("Europe/Berlin")), 20260110)
    }

    func testAPlanMadeHereKeepsItsDayEvenFarFromUTC() {
        for name in ["Pacific/Pago_Pago", "Pacific/Kiritimati", "Europe/Berlin"] {
            XCTAssertEqual(PlanDay.key(midnight(10, in: name), timeZone: zone(name)), 20260610, name)
        }
    }

    private struct Plan: Equatable {
        let date: Date
        var isEmpty = false
    }

    private func plan(on day: Int, in plans: [Plan], at name: String) -> Plan? {
        PlanDay.plan(on: midnight(day, in: name).addingTimeInterval(12 * 3600), in: plans,
                     timeZone: zone(name), date: \.date, isEmpty: \.isEmpty)
    }

    func testTheLookupFindsThePlanFromHome() {
        let home = Plan(date: midnight(10, in: "Europe/Berlin"))

        XCTAssertEqual(plan(on: 10, in: [home], at: "Europe/Istanbul"), home)
        XCTAssertNil(plan(on: 9, in: [home], at: "Europe/Istanbul"))
        XCTAssertNil(plan(on: 11, in: [home], at: "Europe/Istanbul"))
    }

    /// Vor diesem Fix konnten zwei Plaene je Tag entstehen.
    func testOfTwoPlansTheOneWithMealsWinsThenTheOneMadeHere() {
        let home = Plan(date: midnight(10, in: "Europe/Berlin"))
        let here = Plan(date: midnight(10, in: "Europe/Istanbul"))
        let emptyHere = Plan(date: here.date, isEmpty: true)

        XCTAssertEqual(plan(on: 10, in: [home, here], at: "Europe/Istanbul"), here)
        XCTAssertEqual(plan(on: 10, in: [emptyHere, home], at: "Europe/Istanbul"), home)
        XCTAssertEqual(plan(on: 10, in: [emptyHere], at: "Europe/Istanbul"), emptyHere)
    }
}
