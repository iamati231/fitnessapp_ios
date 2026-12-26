import XCTest
@testable import DeltiqCore

/// Auf Zeit nach "Training fortsetzen": was der neue Player aus dem gespeicherten Stand macht.
final class ForTimeResumeTests: XCTestCase {

    private func resume(checked: Int = 9, total: Int = 9, stored: Int?, elapsed: Int, cap: Int? = nil) -> Int? {
        ForTimeResume.finishedSeconds(
            checkedBoxes: checked, totalBoxes: total, storedSeconds: stored, elapsedSeconds: elapsed, capSeconds: cap
        )
    }

    func testAllBoxesCheckedKeepsTheStoredTime() {
        XCTAssertEqual(resume(stored: 754, elapsed: 4_000), 754)
    }

    func testAFinishBeforeTheCapStaysThatTimeAfterTheCapHasPassed() {
        XCTAssertEqual(resume(stored: 754, elapsed: 4_000, cap: 900), 754)
    }

    func testAReachedCapFinishesWithTheCap() {
        XCTAssertEqual(resume(checked: 4, stored: nil, elapsed: 905, cap: 900), 900)
    }

    /// Ein fehlgeschlagenes "Speichern" laesst eine Zeit stehen, ohne dass alles abgehakt war.
    func testAStoredTimeAloneDoesNotFinishTheWorkout() {
        XCTAssertNil(resume(checked: 8, stored: 754, elapsed: 800))
        XCTAssertNil(resume(checked: 8, stored: nil, elapsed: 800, cap: 900))
        XCTAssertNil(resume(checked: 0, total: 0, stored: 754, elapsed: 800))
    }

    /// Beendet vor diesem Stand: keine gespeicherte Zeit, also wie bisher weiterzaehlen statt eine raten.
    func testWithoutAStoredTimeTheClockKeepsRunning() {
        XCTAssertNil(resume(stored: nil, elapsed: 800))
    }
}
