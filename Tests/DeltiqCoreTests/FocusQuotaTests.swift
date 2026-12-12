import XCTest
@testable import DeltiqCore

final class FocusQuotaTests: XCTestCase {

    // MARK: - balanced -> immer 0

    func testBalancedAlwaysZero() {
        for n in 3...7 {
            for dayType in DayType.allCases {
                for days in 1...7 {
                    XCTAssertEqual(
                        FocusQuota.focusSlots(exerciseCount: n, dayType: dayType, daysPerWeek: days, focus: .balanced),
                        0, "balanced n=\(n) dayType=\(dayType) days=\(days)")
                }
            }
        }
    }

    // MARK: - lowerBody: Ganzkörpertag -> ceil(0.5 * n)

    func testLowerBodyFullBody() {
        // ceil(0.5 * n): 3->2, 4->2, 5->3, 6->3, 7->4
        let expected = [3: 2, 4: 2, 5: 3, 6: 3, 7: 4]
        for (n, exp) in expected {
            XCTAssertEqual(
                FocusQuota.focusSlots(exerciseCount: n, dayType: .fullBody, daysPerWeek: 3, focus: .lowerBody),
                exp, "lowerBody fullBody n=\(n)")
        }
    }

    // MARK: - lowerBody: Tag der Fokusregion -> ceil(0.83 * n)

    func testLowerBodyFocusDay() {
        // ceil(0.83 * n): 3->3, 4->4, 5->5, 6->5, 7->6
        let expected = [3: 3, 4: 4, 5: 5, 6: 5, 7: 6]
        for dayType in [DayType.legs, DayType.lower] {
            for (n, exp) in expected {
                XCTAssertEqual(
                    FocusQuota.focusSlots(exerciseCount: n, dayType: dayType, daysPerWeek: 4, focus: .lowerBody),
                    exp, "lowerBody focusDay=\(dayType) n=\(n)")
            }
        }
    }

    // MARK: - lowerBody: Tag der Gegenregion -> 2 bei n>=5, sonst 1

    func testLowerBodyCounterDay() {
        let counterDays: [DayType] = [.push, .pull, .upper, .chest, .back, .shoulders, .arms]
        for dayType in counterDays {
            for n in 3...4 {
                XCTAssertEqual(
                    FocusQuota.focusSlots(exerciseCount: n, dayType: dayType, daysPerWeek: 4, focus: .lowerBody),
                    1, "lowerBody counterDay=\(dayType) n=\(n)")
            }
            for n in 5...7 {
                XCTAssertEqual(
                    FocusQuota.focusSlots(exerciseCount: n, dayType: dayType, daysPerWeek: 4, focus: .lowerBody),
                    2, "lowerBody counterDay=\(dayType) n=\(n)")
            }
        }
    }

    // MARK: - upperBody: Ganzkörpertag -> ceil(0.6 * n)

    func testUpperBodyFullBody() {
        // ceil(0.6 * n): 3->2, 4->3, 5->3, 6->4, 7->5  (wait: ceil(0.6*3)=ceil(1.8)=2, ceil(0.6*4)=ceil(2.4)=3)
        let expected = [3: 2, 4: 3, 5: 3, 6: 4, 7: 5]
        for (n, exp) in expected {
            XCTAssertEqual(
                FocusQuota.focusSlots(exerciseCount: n, dayType: .fullBody, daysPerWeek: 3, focus: .upperBody),
                exp, "upperBody fullBody n=\(n)")
        }
    }

    // MARK: - upperBody: Tag der Fokusregion -> ceil(0.83 * n)

    func testUpperBodyFocusDay() {
        // ceil(0.83 * n): 3->3, 4->4, 5->5, 6->5, 7->6
        let expected = [3: 3, 4: 4, 5: 5, 6: 5, 7: 6]
        let focusDays: [DayType] = [.push, .pull, .upper, .chest, .back, .shoulders, .arms]
        for dayType in focusDays {
            for (n, exp) in expected {
                XCTAssertEqual(
                    FocusQuota.focusSlots(exerciseCount: n, dayType: dayType, daysPerWeek: 4, focus: .upperBody),
                    exp, "upperBody focusDay=\(dayType) n=\(n)")
            }
        }
    }

    // MARK: - upperBody: Tag der Gegenregion -> 3 bei 4 Tagen und n>=6; sonst 2 bei n>=5; sonst 1

    func testUpperBodyCounterDayAt4Days() {
        let counterDays: [DayType] = [.legs, .lower]
        // daysPerWeek == 4, n >= 6 -> 3
        for dayType in counterDays {
            XCTAssertEqual(
                FocusQuota.focusSlots(exerciseCount: 6, dayType: dayType, daysPerWeek: 4, focus: .upperBody),
                3, "upperBody 4days n=6 day=\(dayType)")
            XCTAssertEqual(
                FocusQuota.focusSlots(exerciseCount: 7, dayType: dayType, daysPerWeek: 4, focus: .upperBody),
                3, "upperBody 4days n=7 day=\(dayType)")
            // daysPerWeek == 4, n < 6 -> falls through to n>=5 check
            XCTAssertEqual(
                FocusQuota.focusSlots(exerciseCount: 5, dayType: dayType, daysPerWeek: 4, focus: .upperBody),
                2, "upperBody 4days n=5 day=\(dayType)")
            XCTAssertEqual(
                FocusQuota.focusSlots(exerciseCount: 3, dayType: dayType, daysPerWeek: 4, focus: .upperBody),
                1, "upperBody 4days n=3 day=\(dayType)")
        }
    }

    func testUpperBodyCounterDayNot4Days() {
        let counterDays: [DayType] = [.legs, .lower]
        // daysPerWeek != 4, n >= 5 -> 2; n < 5 -> 1
        for dayType in counterDays {
            for days in [3, 5, 6, 7] {
                XCTAssertEqual(
                    FocusQuota.focusSlots(exerciseCount: 5, dayType: dayType, daysPerWeek: days, focus: .upperBody),
                    2, "upperBody days=\(days) n=5 day=\(dayType)")
                XCTAssertEqual(
                    FocusQuota.focusSlots(exerciseCount: 3, dayType: dayType, daysPerWeek: days, focus: .upperBody),
                    1, "upperBody days=\(days) n=3 day=\(dayType)")
            }
        }
    }

    // MARK: - Ergebnis nie > n, nie < 0

    func testResultBounds() {
        for focus in [TrainingFocus.lowerBody, TrainingFocus.upperBody] {
            for n in [1, 2, 3, 4, 5, 6, 7] {
                for dayType in DayType.allCases {
                    for days in 1...7 {
                        let result = FocusQuota.focusSlots(exerciseCount: n, dayType: dayType, daysPerWeek: days, focus: focus)
                        XCTAssertGreaterThanOrEqual(result, 0, "result < 0 for \(focus) n=\(n) day=\(dayType) days=\(days)")
                        XCTAssertLessThanOrEqual(result, n, "result > n for \(focus) n=\(n) day=\(dayType) days=\(days)")
                    }
                }
            }
        }
    }

    // MARK: - Neutrale Tage (rest, custom, cardio) -> 0

    func testNeutralDaysZero() {
        for dayType in [DayType.rest, DayType.custom, DayType.cardio] {
            for focus in [TrainingFocus.lowerBody, TrainingFocus.upperBody] {
                XCTAssertEqual(
                    FocusQuota.focusSlots(exerciseCount: 6, dayType: dayType, daysPerWeek: 4, focus: focus),
                    0, "neutral dayType=\(dayType) focus=\(focus)")
            }
        }
    }
}
