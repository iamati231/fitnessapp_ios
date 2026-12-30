import XCTest
@testable import DeltiqCore

/// Review PL1-01: ein im Tag-Editor gespeicherter Wochentag darf beim "Verwerfen" im Plan-Editor nicht zurueckspringen.
final class DiscardBaselineTests: XCTestCase {

    func testChangeMadeWhileAwayBecomesTheBaseline() {
        let result = DiscardBaseline.absorbing(["a": 2, "b": 4], left: ["a": 2, "b": 4], now: ["a": 6, "b": 4])

        XCTAssertEqual(result, ["a": 6, "b": 4])
    }

    func testPendingReorderStaysRevertible() {
        let result = DiscardBaseline.absorbing(["a": 2, "b": 4], left: ["a": 4, "b": 2], now: ["a": 4, "b": 2])

        XCTAssertEqual(result, ["a": 2, "b": 4])
    }

    func testOnlyTheValueChangedWhileAwayLeavesThePendingReorder() {
        let result = DiscardBaseline.absorbing(["a": 2, "b": 4], left: ["a": 4, "b": 2], now: ["a": 6, "b": 2])

        XCTAssertEqual(result, ["a": 6, "b": 4])
    }

    func testFirstAppearanceAndNewEntriesChangeNothing() {
        XCTAssertEqual(DiscardBaseline.absorbing(["a": 2], left: [:], now: ["a": 6, "c": 7]), ["a": 2])
        XCTAssertEqual(DiscardBaseline.absorbing(["a": 2], left: ["c": 5], now: ["a": 2, "c": 7]), ["a": 2])
    }
}
