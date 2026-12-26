import XCTest
@testable import DeltiqCore

/// Regeln, um den Start-Check nach dem Onboarding im Profil nachzuholen oder zu korrigieren.
final class BaselineRecheckTests: XCTestCase {

    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func check(safety: SafetyStatus?, intensity: FirstWeekIntensity = .comfortablyChallenging) -> BaselineAssessment {
        BaselineAssessment(date: date, source: .selfAssessment, safetyStatus: safety, desiredFirstWeekIntensity: intensity)
    }

    func testWithoutAStoredCheckTheStatusIsMissing() {
        XCTAssertEqual(BaselineRecheck.status(of: nil), .missing)
    }

    func testAnAnsweredCheckShowsItsDate() {
        XCTAssertEqual(BaselineRecheck.status(of: check(safety: .clear)), .recorded(date))
        XCTAssertEqual(BaselineRecheck.status(of: check(safety: .flagged)), .recorded(date))
    }

    /// Ohne Sicherheitsantwort wertet der Evaluator alles als "sehr niedrig" - nur ein neuer Check hebt das auf.
    func testAnOldCheckWithoutSafetyAnswerAsksForARedo() {
        XCTAssertEqual(BaselineRecheck.status(of: check(safety: nil)), .needsRedo)
    }

    func testOnlyExperiencedUsersGetNoGuidedTest() {
        XCTAssertTrue(BaselineRecheck.offersGuidedTest(for: .starter))
        XCTAssertTrue(BaselineRecheck.offersGuidedTest(for: .returner))
        XCTAssertTrue(BaselineRecheck.offersGuidedTest(for: nil))
        XCTAssertFalse(BaselineRecheck.offersGuidedTest(for: .experienced))
    }

    func testARedoKeepsOnlyTheStoredWishForWeekOne() {
        var old = check(safety: nil, intensity: .veryEasy)
        old.pushSelfAssessment = .easy
        let new = check(safety: .clear)
        var expected = new
        expected.desiredFirstWeekIntensity = .veryEasy

        XCTAssertEqual(BaselineRecheck.keepingFirstWeekWish(of: old, in: new), expected)
    }

    func testAFirstCheckStaysAsItIs() {
        let new = check(safety: .clear, intensity: .knowMyBody)
        XCTAssertEqual(BaselineRecheck.keepingFirstWeekWish(of: nil, in: new), new)
    }
}
