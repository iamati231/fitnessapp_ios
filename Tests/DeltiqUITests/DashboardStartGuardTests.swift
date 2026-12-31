import XCTest

/// Review UI1-03/UI1-12: Trainingsstart auf dem Dashboard.
final class DashboardStartGuardTests: XCTestCase {

    /// Ohne Uebungen verwarf der Konfliktdialog die offenen Trainings und startete danach nichts.
    func testStartButtonIsDisabledWhenThereIsNothingToStart() throws {
        let source = try UISourceScan.code(of: "DashboardView.swift")
        let body = try XCTUnwrap(
            UISourceScan.functionBody(startingAt: "private func activeWorkoutButton(", in: source))

        XCTAssertTrue(body.contains("let nothingToStart = matchingOpen == nil && !hasExercises"))
        XCTAssertTrue(body.contains("!openSessions.isEmpty && !nothingToStart"))
        XCTAssertTrue(body.contains(".disabled(nothingToStart)"))
    }

    /// Ein zweites offenes Training waere in der Fortsetzen-Kachel unsichtbar.
    func testAdHocButtonsAskBeforeStartingNextToAnOpenWorkout() throws {
        let source = try UISourceScan.code(of: "DashboardView.swift")
        let body = try XCTUnwrap(
            UISourceScan.functionBody(startingAt: "private func requestAdHocWorkout()", in: source))

        XCTAssertTrue(body.contains("guard openSessions.isEmpty else {"))
        XCTAssertTrue(body.contains("showingActiveSessionConflict = true"))
        // Die Definition und die beiden Buttons; kein Button ruft den Start direkt auf.
        XCTAssertEqual(source.components(separatedBy: "requestAdHocWorkout()").count - 1, 3)
    }
}
