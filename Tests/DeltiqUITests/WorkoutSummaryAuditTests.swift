import XCTest

/// Guards in the workout summary and its history editor that have no test seam outside a rendered view.
final class WorkoutSummaryAuditTests: XCTestCase {
    private func body(_ marker: String) throws -> String {
        let code = try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
        return try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: code), marker)
    }

    /// Review TR3-11: removing an exercise in the history gives its kilometres back to the shoe or bike.
    func testRemovingAnExerciseBooksItsKilometresBackBeforeDeleting() throws {
        let body = try body("private func removeExerciseFromSession(")
        let booking = try XCTUnwrap(body.range(
            of: "GearOdometer.book(deltaKm: -GearDistance.total(of: logsToDelete.map(\\.distanceKm)), to: session.gear)"))
        let deletion = try XCTUnwrap(body.range(of: "modelContext.delete(log)"))
        XCTAssertLessThan(booking.lowerBound, deletion.lowerBound)
    }
}
