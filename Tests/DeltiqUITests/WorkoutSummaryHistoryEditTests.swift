import XCTest

/// App-Review UI2: Bearbeiten und Loeschen im Verlauf (`WorkoutSummaryView`). UI-Code, darum Quelltext-Pruefung.
final class WorkoutSummaryHistoryEditTests: XCTestCase {
    private func code() throws -> String {
        try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
    }

    /// UI2-21: ein im Verlauf nachgetragener Satz gehoert zum Tag des Trainings, nicht zu heute. Je Uebung um ihre
    /// Stelle versetzt, damit zwei gleichnamige Bloecke beim Wiederherstellen beide bleiben (Review zu PR 427).
    func testSetsAddedInTheHistoryCarryTheSessionDate() throws {
        let code = try code()
        let calls = code.components(separatedBy: "ExerciseLog(\n").dropFirst()
        XCTAssertEqual(calls.count, 3)
        for call in calls {
            let head = String(call.prefix(80))
            XCTAssertTrue(head.contains("date: historyLogDate(exercise)"), head)
        }
        let date = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func historyLogDate(", in: code))
        XCTAssertTrue(date.contains("session.startTime.addingTimeInterval(TimeInterval(exercise.orderIndex))"), date)
    }

    /// UI2-22: eine nachgetragene Bibliotheksuebung behaelt Vorlage und Muskelgruppe.
    func testAnExerciseAddedInTheHistoryKeepsItsTemplate() throws {
        let body = try XCTUnwrap(UISourceScan.functionBody(
            startingAt: "private func addExerciseToSession(from template:", in: try code()))
        for field in [
            "exerciseTemplateID: template.id", "isCompound: template.isSystemCompound",
            "primaryMuscle: template.primaryMuscle", "equipment: template.equipment",
            "recoveryClass: template.recoveryClass",
            "exercise.enduranceSportKind = template.enduranceSportKind",
        ] {
            XCTAssertTrue(body.contains(field), field)
        }
    }

    /// UI2-12: "geloescht" steht schon da; die Loeschung darf nicht mit der App verloren gehen.
    func testAPendingDeleteRunsWhenTheScreenOrTheAppIsLeft() throws {
        let code = try code()
        XCTAssertTrue(code.contains("if phase == .background { commitPendingDelete() }"))
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func commitPendingDelete()", in: code))
        XCTAssertTrue(body.contains("deleteEntireSession()"))
        XCTAssertTrue(code.contains("commitPendingDelete()\n                deletedWhileAway = true"))
    }
}
