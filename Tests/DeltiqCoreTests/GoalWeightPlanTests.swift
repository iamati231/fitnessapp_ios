import XCTest
@testable import DeltiqCore

final class GoalWeightPlanTests: XCTestCase {

    private func direction(goal: Double?, current: Double?, heightCm: Double = 180) -> GoalWeightDirection? {
        GoalWeightDirection.towards(goalKg: goal, currentKg: current, heightCm: heightCm)
    }

    func testAHigherGoalMeansGain() {
        XCTAssertEqual(direction(goal: 85, current: 80), .gain)
    }

    func testALowerGoalMeansLoss() {
        XCTAssertEqual(direction(goal: 80, current: 90), .lose)
    }

    func testWithinHalfAKiloOfTheGoalThereIsNothingToSuggest() {
        XCTAssertNil(direction(goal: 80, current: 79.5))
        XCTAssertNil(direction(goal: 80, current: 80.5))
        XCTAssertEqual(direction(goal: 80, current: 79.4), .gain)
    }

    func testMissingOrInvalidValuesGiveNoSuggestion() {
        XCTAssertNil(direction(goal: nil, current: 80))
        XCTAssertNil(direction(goal: 80, current: nil))
        XCTAssertNil(direction(goal: 0, current: 80))
        XCTAssertNil(direction(goal: 80, current: 0))
    }

    func testNoLossTowardsAnUnderweightGoal() {
        // 52 kg bei 170 cm sind ein BMI von 18,0.
        XCTAssertNil(direction(goal: 52, current: 60, heightCm: 170))
        XCTAssertEqual(direction(goal: 52, current: 45, heightCm: 170), .gain)
    }

    func testWeeklyPaceFollowsTheCalorieAdjustment() {
        XCTAssertEqual(GoalWeightPace.kgPerWeek(dailyKcalAdjustment: -500), 3500.0 / 7700.0, accuracy: 1e-9)
    }

    func testWeeksAreRoundedUpWithoutFloatingPointSlip() {
        XCTAssertEqual(GoalWeightPace.weeks(fromKg: 90, toKg: 85, dailyKcalAdjustment: -500), 11)
        XCTAssertEqual(GoalWeightPace.weeks(fromKg: 61.4, toKg: 64.4, dailyKcalAdjustment: 300), 11)
        XCTAssertEqual(GoalWeightPace.weeks(fromKg: 80, toKg: 80.8, dailyKcalAdjustment: 300), 3)
        XCTAssertNil(GoalWeightPace.weeks(fromKg: 80, toKg: 85, dailyKcalAdjustment: 0))
    }
}
