import XCTest

/// Guards in the workout summary and its history editor that have no test seam outside a rendered view.
final class WorkoutSummaryAuditTests: XCTestCase {
    private func body(_ marker: String) throws -> String {
        let code = try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
        return try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: code), marker)
    }

    /// Review TR3-05: no way of removing or changing sets leaves the records behind.
    func testRecordsAreRebuiltAfterEveryRemoval() throws {
        let code = try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
        XCTAssertTrue(try body("private func rebuildRecords() -> Bool {").contains("PersonalRecordSync.rebuild("))
        // Left the history editor without "done".
        XCTAssertTrue(code.contains("if isEditingHistory {\n                rebuildRecords()"))
        // Fresh summary: another cardio machine, and swipe to delete.
        XCTAssertTrue(code.contains("if !isReadOnly { rebuildRecords() }"))
        XCTAssertTrue(try body("private func deleteSets(").contains("if !isReadOnly {\n            rebuildRecords()"))
        // Deleting the whole workout, only after it is gone.
        let delete = try body("private func deleteEntireSession() {")
        let failure = try XCTUnwrap(delete.range(of: "isDeleted = false"))
        let rebuild = try XCTUnwrap(delete.range(of: "rebuildRecords()"))
        XCTAssertLessThan(failure.upperBound, rebuild.lowerBound)
    }

    /// Review TR3-06: the history date picker moves end and set dates too.
    func testHistoryDatePickerMovesTheWholeWorkout() throws {
        let code = try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
        XCTAssertFalse(code.contains("DatePicker(selection: $session.startTime"))
        XCTAssertTrue(code.contains("session.moveStart(to: $0)"))
    }

    /// Review TR3-09: history weights are typed and shown in the unit of the settings.
    func testSummaryShowsAndStoresWeightsInTheChosenUnit() throws {
        let code = try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
        XCTAssertFalse(code.contains(" kg ×"))
        XCTAssertFalse(code.contains("\\(sign)\\(abs(delta).formattedWholeOrTwoDecimals) kg"))
        XCTAssertFalse(code.contains("value: $log.weight"))
        for call in ["PRCelebration.make(from: detectedPRs", "PRCelebration.make(from: detectedPR.map"] {
            let file = call.contains("detectedPR.map") ? "Workout/TimedWorkoutPlayerView.swift" : "Workout/ActiveWorkoutView.swift"
            let source = try UISourceScan.code(of: file)
            let start = try XCTUnwrap(source.range(of: call), call)
            XCTAssertTrue(source[start.lowerBound...].prefix(250).contains("texts: .localized"), call)
        }
    }

    /// Review TR3-10: the badges are the stored records, as in the record collection. Warm-up and cool-down sets are
    /// already left out when those are written (`PersonalRecordSync`, tested in DeltiqData).
    func testBadgesShowTheStoredRecordsInsteadOfDetectingAgain() throws {
        let code = try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
        XCTAssertFalse(code.contains("PRDetector.detectPRs("))
        XCTAssertTrue(try body("private var storedRecords: [StoredRecord] {").contains("session.personalRecords"))
    }

    /// Review TR3-15: redraws (every keystroke in the history editor) must not load all sets again.
    func testSummaryDoesNotQueryEverySetOfTheStore() throws {
        let code = try UISourceScan.code(of: "Workout/WorkoutSummaryView.swift")
        XCTAssertFalse(code.contains("var allLogs"))
        XCTAssertTrue(code.contains("@State private var achievements"))
        XCTAssertTrue(try body("private func refreshAchievements()").contains("guard !isReadOnly else { return [] }"))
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
