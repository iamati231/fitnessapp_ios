import XCTest

/// Review GE1-02: der Tempotag besteht aus zwei Laeufen (Einlaufen + Tempo). Die Vorschauzeile zeigte dafuer
/// "2 Uebungen" statt der Dauer.
final class PlanBuilderCardioDayLineTests: XCTestCase {

    func testTheScopeLineSumsTheRunsOfACardioDay() throws {
        let source = try UISourceScan.contents(of: "Workout/PlanBuilderView.swift")
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func scopeLine(for spec: DaySpec)", in: source))
        XCTAssertTrue(body.contains("cardioMinutes.reduce(0, +)"), body)
        XCTAssertFalse(body.contains("return durationText"), "die alte Zeile kannte nur den Tag mit einem Lauf")
    }
}
