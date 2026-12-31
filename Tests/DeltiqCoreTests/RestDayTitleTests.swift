import XCTest
@testable import DeltiqCore

/// Audit S7-02: ein Ruhetag, der noch den Platzhalter "Tag N" traegt, zeigt den Ruhetag-Titel.
final class RestDayTitleTests: XCTestCase {
    private func replaces(
        _ type: DayType = .rest, name: String = "Tag 2", customName: String? = nil, key: String? = nil
    ) -> Bool {
        RestDayTitle.replacesPlaceholder(type: type, name: name, customName: customName, localizationKey: key)
    }

    func testARestDayWithThePlaceholderShowsTheRestTitle() {
        XCTAssertTrue(replaces())
        XCTAssertTrue(replaces(name: "Tag 12"))
        // Der Start-Durchlauf schreibt den Platzhalter auch als `customName` fest.
        XCTAssertTrue(replaces(customName: "Tag 2"))
        XCTAssertTrue(replaces(customName: "", key: ""))
        // Review PL1-24: neue Tage tragen den Platzhalter jetzt mit Schluessel.
        XCTAssertTrue(replaces(key: "planEditor.day.numbered#2"))
    }

    func testATrainingDayKeepsThePlaceholder() {
        XCTAssertFalse(replaces(.chest))
        XCTAssertFalse(replaces(.custom))
    }

    func testANamedRestDayKeepsItsName() {
        XCTAssertFalse(replaces(name: "Push"))
        XCTAssertFalse(replaces(name: "Tag 2: Beine"))
        XCTAssertFalse(replaces(name: "Tag "))
        XCTAssertFalse(replaces(customName: "Brust"))
        XCTAssertFalse(replaces(key: "plan.day.push"))
    }
}
