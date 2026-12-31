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

    /// Review AN1-16: ein Rezept aus dem Plan stand mit 00:00 Uhr im Tagebuch.
    func testPlanMealsGetARealTime() {
        XCTAssertEqual(SelectedDay.planMoment(on: date(2, 0), mealType: .lunch, now: date(2, 9, 30), calendar: calendar),
                       date(2, 9, 30), "heute die jetzige Uhrzeit")
        let usual: [(MealType, Int)] = [(.breakfast, 8), (.lunch, 12), (.snack, 16), (.dinner, 19)]
        for (mealType, hour) in usual {
            XCTAssertEqual(SelectedDay.planMoment(on: date(3, 0), mealType: mealType, now: date(2, 9), calendar: calendar),
                           date(3, hour), "\(mealType)")
            XCTAssertEqual(MealType.suggested(for: Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date())!),
                           mealType, "die uebliche Uhrzeit liegt im Fenster der Mahlzeitart")
        }
    }
}
