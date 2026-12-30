import XCTest
@testable import DeltiqCore

/// Review TR3-01: die naechste Vorgabe wurde vom alten Vorschlag gerechnet statt vom gehobenen Gewicht. Vorschlag 50,
/// gehoben 60 ergab 52,5 - und das stand beim naechsten Training vorausgefuellt.
final class ProgressionBaseTests: XCTestCase {

    private func base(_ stored: Double?, _ lifted: Double?, reduction: Bool = false) -> Double? {
        ProgressionEvaluator.progressionBase(stored: stored, lifted: lifted, reductionActive: reduction)
    }

    func testTheLiftedWeightIsTheBase() {
        XCTAssertEqual(base(50, 60), 60)
        XCTAssertEqual(base(80, 60), 60)
        XCTAssertEqual(base(80, 90), 90)
    }

    func testARunningReductionKeepsTheStoredSuggestion() {
        XCTAssertEqual(base(50, 60, reduction: true), 50)
        XCTAssertEqual(base(90, 70, reduction: true), 90)
    }

    /// 0 heisst "keiner" (im Editor getippt).
    func testWithoutASuggestionTheLiftedWeightCounts() {
        XCTAssertEqual(base(nil, 10), 10)
        XCTAssertEqual(base(nil, 10, reduction: true), 10)
        XCTAssertEqual(base(0, 10, reduction: true), 10)
    }

    func testWithoutALiftedWeightTheSuggestionStays() {
        XCTAssertEqual(base(40, nil), 40)
        XCTAssertEqual(base(40, 0), 40)
        XCTAssertNil(base(nil, 0))
    }
}

/// Review GE2-01: ohne gespeicherten Vorschlag ist das zuletzt gehobene Gewicht die Basis einer Reduktion.
final class LatestLiftedWeightTests: XCTestCase {

    private let monday = Date(timeIntervalSince1970: 1_000_000)
    private let thursday = Date(timeIntervalSince1970: 1_300_000)

    func testTheHeaviestSetOfTheLatestSessionCounts() {
        let logs = [(session: monday, weight: 80.0), (session: thursday, weight: 55.0), (session: thursday, weight: 60.0)]
        XCTAssertEqual(ProgressionEvaluator.latestLiftedWeight(logs), 60)
    }

    /// Eine spaetere Einheit nur mit Koerpergewicht aendert nichts an der zuletzt benutzten Last.
    func testSessionsWithoutWeightAreSkipped() {
        XCTAssertEqual(ProgressionEvaluator.latestLiftedWeight([(session: monday, weight: 40.0), (session: thursday, weight: 0.0)]), 40)
        XCTAssertNil(ProgressionEvaluator.latestLiftedWeight([(session: monday, weight: 0.0)]))
        XCTAssertNil(ProgressionEvaluator.latestLiftedWeight([]))
    }
}
