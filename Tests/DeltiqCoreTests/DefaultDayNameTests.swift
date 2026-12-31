import XCTest
@testable import DeltiqCore

/// Review PL1-13/PL1-24: neue Trainingstage bekommen die erste freie Nummer und einen Katalog-Schluessel.
final class DefaultDayNameTests: XCTestCase {
    func testTheFirstFreeNumberIsUsed() {
        XCTAssertEqual(DefaultDayName.numbered(taken: []).name, "Tag 1")
        // Nach dem Loeschen von "Tag 1" darf kein zweites "Tag 2" entstehen.
        XCTAssertEqual(DefaultDayName.numbered(taken: ["Tag 2"]).name, "Tag 1")
        XCTAssertEqual(DefaultDayName.numbered(taken: ["Tag 1", "Tag 2", "Push"]).name, "Tag 3")
    }

    func testTheKeyCarriesTheSameNumber() {
        let next = DefaultDayName.numbered(taken: ["Tag 1"])
        XCTAssertEqual(next.localizationKey, "planEditor.day.numbered#2")
    }

    func testRestDaysUseTheRestKey() {
        XCTAssertEqual(DefaultDayName.rest.name, "Ruhetag")
        XCTAssertEqual(DefaultDayName.rest.localizationKey, "day.restDay.title")
    }
}
