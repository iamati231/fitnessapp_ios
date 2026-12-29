import XCTest
@testable import DeltiqCore

final class ActivitySuggestionTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 18))!
    }

    private func daysAgo(_ days: Int, hour: Int = 9) -> Date {
        let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))!
        return calendar.date(byAdding: .hour, value: hour, to: day)!
    }

    /// `perWeek` Trainingstage in jeder der letzten vier Wochen, bei jemandem,
    /// der schon länger loggt.
    private func weeklyTrainings(_ perWeek: Int) -> [Date] {
        (0..<4).flatMap { week in (0..<perWeek).map { daysAgo(week * 7 + $0) } } + [daysAgo(100)]
    }

    private func suggest(steps: [Double] = [], trainings: [Date] = []) -> ActivitySuggestion? {
        ActivitySuggestion.from(dailySteps: steps, trainingDates: trainings, now: now, calendar: calendar)
    }

    private func week(_ steps: Double) -> [Double] { Array(repeating: steps, count: 7) }

    func testNoDataGivesNoSuggestion() {
        XCTAssertNil(suggest())
    }

    func testSixDaysOfStepsAreNotEnough() {
        XCTAssertNil(suggest(steps: Array(repeating: 12_000, count: 6)))
        XCTAssertEqual(suggest(steps: week(12_000))?.level, .active)
    }

    func testStepBands() {
        let expected: [(Double, ActivityLevel)] = [
            (4_999, .sedentary), (5_000, .light), (7_499, .light),
            (7_500, .moderate), (9_999, .moderate), (10_000, .active),
            (12_499, .active), (12_500, .veryActive)
        ]
        for (steps, level) in expected {
            XCTAssertEqual(suggest(steps: week(steps))?.level, level, "\(steps) Schritte")
        }
    }

    func testDaysWithoutStepsDoNotLowerTheAverage() {
        let suggestion = suggest(steps: week(8_000) + Array(repeating: 0, count: 10))
        XCTAssertEqual(suggestion?.averageSteps, 8_000)
    }

    func testTrainingDaysSetTheLevel() {
        XCTAssertEqual(suggest(trainings: weeklyTrainings(1))?.level, .light)
        XCTAssertEqual(suggest(trainings: weeklyTrainings(2))?.level, .light)
        XCTAssertEqual(suggest(trainings: weeklyTrainings(3))?.level, .moderate)
        XCTAssertEqual(suggest(trainings: weeklyTrainings(5))?.level, .moderate)
        XCTAssertEqual(suggest(trainings: weeklyTrainings(6))?.level, .active)
        XCTAssertEqual(suggest(trainings: weeklyTrainings(7))?.level, .active)
    }

    func testSeveralSessionsOnOneDayCountOnce() {
        let fourDays = [1, 8, 15, 22].flatMap { day in [daysAgo(day, hour: 7), daysAgo(day, hour: 19)] }
        XCTAssertEqual(suggest(trainings: fourDays + [daysAgo(27)])?.trainingDaysPerWeek, 1.25)
    }

    func testLessThanOneTrainingDayAWeekSaysNothing() {
        XCTAssertNil(suggest(trainings: [daysAgo(2), daysAgo(9), daysAgo(200)]))
    }

    func testTrainingsBeforeTheLast28DaysDoNotCount() {
        XCTAssertNil(suggest(trainings: [30, 32, 34, 36, 38, 40].map { daysAgo($0) }))
    }

    func testANewUserIsJudgedOnTheWeeksSoFar() {
        // Erstes Training vor 13 Tagen, 8 Trainingstage: 4 pro Woche, nicht 2.
        let trainings = [13, 11, 9, 7, 6, 4, 2, 0].map { daysAgo($0) }
        XCTAssertEqual(suggest(trainings: trainings)?.trainingDaysPerWeek, 4)
    }

    func testTheFirstDaysCountAsAtLeastTwoWeeks() {
        XCTAssertNil(suggest(trainings: [daysAgo(0)]))
        XCTAssertEqual(suggest(trainings: [daysAgo(2), daysAgo(1), daysAgo(0)])?.trainingDaysPerWeek, 1.5)
    }

    func testTheHigherOfStepsAndTrainingsWins() {
        XCTAssertEqual(suggest(steps: week(3_000), trainings: weeklyTrainings(4))?.level, .moderate)
        XCTAssertEqual(suggest(steps: week(11_000), trainings: weeklyTrainings(2))?.level, .active)
    }

    func testASavedPickBeatsTheSuggestion() {
        let suggestion = suggest(steps: week(11_000))
        XCTAssertEqual(ActivityLevel.effective(saved: "light", suggestion: suggestion), .light)
        XCTAssertEqual(ActivityLevel.effective(saved: "very_active", suggestion: suggestion), .veryActive)
        XCTAssertEqual(ActivityLevel.effective(saved: "", suggestion: suggestion), .active)
        XCTAssertEqual(ActivityLevel.effective(saved: "", suggestion: nil), .moderate)
    }

    func testTheSuggestionKeepsItsBasis() {
        let suggestion = suggest(steps: week(6_000), trainings: weeklyTrainings(4))
        XCTAssertEqual(suggestion?.averageSteps, 6_000)
        XCTAssertEqual(suggestion?.trainingDaysPerWeek, 4)
    }
}
