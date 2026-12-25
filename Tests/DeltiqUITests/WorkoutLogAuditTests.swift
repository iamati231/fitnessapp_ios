import Foundation
import XCTest

/// Audit 25.12.2026, Paket Training/Player: Uebungen, Saetze und ihre Anzeige (S5-01, S5-02, S5-05, S7-02).
final class WorkoutLogAuditTests: XCTestCase {

    // MARK: - S5-05: keine doppelte Positionsnummer

    func testNewExercisesGetAFreePosition() throws {
        for file in ["Workout/ActiveWorkoutView.swift", "Workout/DayEditorView.swift"] {
            let source = try UISourceScan.code(of: file)
            XCTAssertFalse(source.contains("orderIndex: day.activeExercises.count"), file)
            XCTAssertTrue(source.contains("nextOrderIndex("), file)
        }
    }

    func testRemovingAnAdHocExerciseMatchesTheInstanceFirst() throws {
        let writer = try UISourceScan.code(of: "../DeltiqData/TrainingDayContentSnapshotWriter.swift")
        let remove = try body("public static func recordAdHocExerciseRemoved(", in: writer)
        XCTAssertTrue(remove.contains("instanceID"))
        // Nach einem Backup-Restore traegt die Uebung eine neue Kennung: dann Vorlage und Position.
        XCTAssertTrue(remove.contains("exerciseTemplateID"))
        XCTAssertTrue(remove.contains("exercises.remove(at: index)"), "genau ein Eintrag")
    }

    // MARK: - S5-02: Verwerfen loescht die Saetze

    func testEveryDiscardPathRemovesTheSets() throws {
        let paths = [
            ("Workout/ActiveWorkoutView.swift", "private func discardWorkout() {"),
            ("DashboardView.swift", "private func discardOtherOpenSessionsAndStartNew() {"),
            ("Workout/DayEditorView.swift", "private func discardOpenSessionAndStartNew() {"),
        ]
        for (file, marker) in paths {
            let discard = try body(marker, in: try UISourceScan.code(of: file))
            XCTAssertTrue(discard.contains("deleteWithLogs(in: modelContext)"), "\(file) \(marker)")
        }
    }

    func testExerciseDetailCountsOnlyFinishedWorkouts() throws {
        let detail = try UISourceScan.code(of: "Workout/ExerciseDetailView.swift")
        let logs = try body("private var logs: [ExerciseLog] {", in: detail)
        XCTAssertTrue(logs.contains("session?.isCompleted == true"))
    }

    // MARK: - S5-01: jeder Rekord in seiner Einheit

    func testEveryRecordTypeIsShownInItsOwnUnit() throws {
        let detail = try UISourceScan.code(of: "Workout/ExerciseDetailView.swift")
        let section = try body("private var prSection: some View {", in: detail)
        XCTAssertTrue(section.contains("formatRecord(pr)"))
        XCTAssertFalse(section.contains("formatWeight(pr.value)"))

        let format = try body("private func formatRecord(", in: detail)
        for kind in [".maxReps", ".maxHoldSeconds", ".longestDistance", ".fastestPace", ".mostRounds", ".fastestTime"] {
            XCTAssertTrue(format.contains(kind), kind)
        }
    }

    func testHeldSetsAreShownInSeconds() throws {
        let detail = try UISourceScan.code(of: "Workout/ExerciseDetailView.swift")
        XCTAssertTrue(try body("private func recentSetText(", in: detail).contains("resolvedIsTimeBased"))
    }

    // MARK: - S7-02: Ruhetag laesst sich wieder aendern

    func testTheRestDayViewKeepsTheTypePicker() throws {
        let editor = try UISourceScan.code(of: "Workout/DayEditorView.swift")
        XCTAssertTrue(try body("private var restDayLayout: some View {", in: editor).contains("dayTypePicker"))
        XCTAssertTrue(try body("private var dayTypePicker: some View {", in: editor).contains("selection: $day.type"))
        XCTAssertTrue(try body("private var metaSection: some View {", in: editor).contains("dayTypePicker"))
    }

    /// Der neue Typ-Waehler macht aus einem Ruhetag einen Trainingstag: der Titel darf nicht "Ruhetag" bleiben.
    func testAConvertedRestDayLosesTheRestTitle() throws {
        let names = try UISourceScan.code(of: "Extensions/TrainingDay+DisplayName.swift")
        let system = try body("public var localizedSystemName: String {", in: names)
        XCTAssertTrue(system.contains("type != .rest"))
        XCTAssertTrue(system.contains("String(localized: type.localizedName)"))
        XCTAssertTrue(try body("public var displayName: String {", in: names).contains("return localizedSystemName"))

        let seeder = try UISourceScan.code(of: "../DeltiqData/LibrarySeeder.swift")
        let backfill = try body("public static func backfillCustomNamesIfNeeded(", in: seeder)
        XCTAssertTrue(backfill.contains("if day.name == \"Ruhetag\" { return true }"))
    }

    // MARK: - Hilfen

    private func body(_ marker: String, in source: String) throws -> String {
        try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: source), "nicht gefunden: \(marker)")
    }
}
