import XCTest

/// Audit-Fund (Modul 19, SetRow). `initializeOnce()` prüfte `previousLog`
/// (irgendein historischer Log für denselben rohen Set-Index aus EINER
/// FRÜHEREN Session) vor `seedLog` (DEL-157: Log des Satzes direkt darüber in
/// DIESER Session, extra für per "+ Satz" dynamisch hinzugefügte Sätze
/// gedacht). Existierte für denselben rohen Index irgendein alter Log, gewann
/// er immer gegen seedLog - DEL-157s Vererbung vom Satz direkt darüber in der
/// laufenden Session griff dann nie.
///
/// Die Reihenfolge selbst prueft `SetSlotsTests.testPrecedence` mit Werten; hier
/// nur, dass die Zeile die drei Quellen an die richtigen Stellen gibt.
final class SetRowSeedLogPriorityTests: XCTestCase {
    func testTheRowHandsItsThreeSourcesToThePrefill() throws {
        let code = try UISourceScan.code(of: "Workout/SetRow.swift")
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func initializeOnce() {", in: code))

        XCTAssertTrue(body.contains("SetSlots.prefill("))
        XCTAssertTrue(body.contains("existing: existingLog.map"))
        XCTAssertTrue(body.contains("above: seedLog.map"))
        XCTAssertTrue(body.contains("previous: previousLog.map"))
    }
}
