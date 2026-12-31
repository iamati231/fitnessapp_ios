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

    /// Review PL2-10: was die App selbst benannt hat, darf nie als eigener Name festgeschrieben werden.
    func testNamesTheAppGaveAreRecognised() {
        XCTAssertTrue(DefaultDayName.isAppGiven(name: "Tag 2", localizationKey: "planEditor.day.numbered#2", isInPlan: true))
        XCTAssertTrue(DefaultDayName.isAppGiven(name: "Spontanes Training", localizationKey: nil, isInPlan: false))
        XCTAssertTrue(DefaultDayName.isAppGiven(
            name: "Spontanes Workout", localizationKey: "session.adHoc.dayName", isInPlan: false
        ))
        // Alte "+"-Tage ohne Schluessel und selbst so genannte Plantage bleiben, wie sie sind.
        XCTAssertFalse(DefaultDayName.isAppGiven(name: "Tag 2", localizationKey: nil, isInPlan: true))
        XCTAssertFalse(DefaultDayName.isAppGiven(name: "Spontanes Training", localizationKey: nil, isInPlan: true))
        XCTAssertFalse(DefaultDayName.isAppGiven(name: "Push", localizationKey: nil, isInPlan: false))
    }

    func testRestDaysUseTheRestKey() {
        XCTAssertEqual(DefaultDayName.rest.name, "Ruhetag")
        XCTAssertEqual(DefaultDayName.rest.localizationKey, "day.restDay.title")
    }
}
