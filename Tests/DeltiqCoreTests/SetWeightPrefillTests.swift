import XCTest
// Bewusst ohne `@testable`: so faellt auf, wenn `DeltiqUI` die Funktion nicht sehen koennte.
import DeltiqCore

/// Vorbelegung des Gewichtsfelds aus Planwert und letztem Satz (`SetRow.initializeOnce`).
final class SetWeightPrefillTests: XCTestCase {
    private let restoredAt = Date(timeIntervalSince1970: 1_800_000_000)
    private var beforeRestore: Date { restoredAt.addingTimeInterval(-86_400) }
    private var afterRestore: Date { restoredAt.addingTimeInterval(86_400) }

    private func weight(planned: Double?, last: Double, loggedAt: Date? = nil, sessionStart: Date? = nil,
                        restored: Date? = nil) -> Double? {
        SetWeightPrefill.weight(planned: planned, lastWeight: last, lastLoggedAt: loggedAt ?? beforeRestore,
                                lastSessionStartedAt: sessionStart, deloadRestoredAt: restored)
    }

    /// Absenz-Reduktion oder Korrektur nach unten von Hand.
    func testLowerPlanBeatsLastLog() {
        XCTAssertEqual(weight(planned: 85, last: 100), 85)
    }

    /// Die Progression hat den Plan angehoben: ob er zulegt, entscheidet der Nutzer.
    func testHigherPlanDoesNotReplaceLastLog() {
        XCTAssertEqual(weight(planned: 102.5, last: 100), 100)
    }

    /// Der letzte Satz stammt aus der Deload-Woche, `endDeload` hat den Plan zurueckgestellt.
    func testAfterDeloadThePlanBeatsTheDeloadLog() {
        XCTAssertEqual(weight(planned: 100, last: 50, restored: restoredAt), 100)
    }

    /// Ab dem ersten Satz nach dem Deload gilt wieder die normale Regel.
    func testLogAfterDeloadEndWinsAgain() {
        XCTAssertEqual(weight(planned: 100, last: 95, loggedAt: afterRestore, restored: restoredAt), 95)
    }

    /// Der Deload kann waehrend eines offenen Trainings enden. Bereits angezeigte Felder tragen dann noch das
    /// Deload-Gewicht, deshalb zaehlt der Beginn der Einheit und nicht der Zeitpunkt des Satzes.
    func testSetFromASessionStartedBeforeDeloadEndDoesNotPullThePlanDown() {
        XCTAssertEqual(weight(planned: 100, last: 50, loggedAt: afterRestore, sessionStart: beforeRestore,
                              restored: restoredAt), 100)
        XCTAssertEqual(weight(planned: 100, last: 95, loggedAt: afterRestore, sessionStart: afterRestore,
                              restored: restoredAt), 95)
    }

    func testPlanLoweredAfterDeloadStillWins() {
        XCTAssertEqual(weight(planned: 40, last: 50, restored: restoredAt), 40)
        XCTAssertEqual(weight(planned: 85, last: 100, loggedAt: afterRestore, restored: restoredAt), 85)
    }

    /// Ein Satz genau zum Zeitpunkt des Deload-Endes zaehlt schon als danach.
    func testLogAtTheRestoreInstantCountsAsAfter() {
        XCTAssertEqual(weight(planned: 100, last: 95, loggedAt: restoredAt, restored: restoredAt), 95)
    }

    func testWithoutPlanTheLastLogCounts() {
        XCTAssertEqual(weight(planned: nil, last: 50, restored: restoredAt), 50)
    }

    func testLogWithoutWeightFallsBackToPlan() {
        XCTAssertEqual(weight(planned: 100, last: 0), 100)
        XCTAssertNil(weight(planned: nil, last: 0))
    }
}
