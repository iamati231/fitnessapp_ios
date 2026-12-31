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
        // Die Reihenfolge (Kennung, sonst Vorlage und Position) pruefen die Tests zu `entryIndex` im Kern.
        for marker in [
            "public static func recordAdHocExerciseRemoved(",
            "public static func recordAdHocExerciseEdited(",
            "public static func recordSetCountChange(",
        ] {
            XCTAssertTrue(try body(marker, in: writer).contains("entryIndex(of: exercise"), marker)
        }
        let helper = try body("private static func entryIndex(of exercise: Exercise", in: writer)
        XCTAssertTrue(helper.contains("instanceID: exercise.instanceID"))
        XCTAssertTrue(helper.contains("exerciseTemplateID: exercise.exerciseTemplateID"))
        let remove = try body("public static func recordAdHocExerciseRemoved(", in: writer)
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
        XCTAssertTrue(try body("private var dayTypePicker: some View {", in: editor).contains("selectDayType($0)"))
        XCTAssertTrue(try body("private var metaSection: some View {", in: editor).contains("dayTypePicker"))
    }

    /// Ein umgewandelter Ruhetag bekommt einen eigenen Namen: `day.name` landet in `WorkoutSession.dayName`
    /// und ist dort Teil des Rekord-Schluessels. Verwerfen bringt den Ruhetag-Namen zurueck.
    func testAConvertedRestDayIsRenamedAndDiscardBringsTheNameBack() throws {
        let editor = try UISourceScan.code(of: "Workout/DayEditorView.swift")
        XCTAssertFalse(editor.contains("selection: $day.type"))
        let select = try body("private func selectDayType(", in: editor)
        XCTAssertTrue(select.contains("day.changeType(to: type)"))
        XCTAssertTrue(select.contains("day.name = snapshot.name"), "Zurueck zum Ruhetag im selben Formular")

        let snapshot = try body("struct TrainingDaySnapshot: Equatable {", in: editor)
        XCTAssertTrue(snapshot.contains("day.name = name"))
        XCTAssertTrue(snapshot.contains("day.localizationKey = localizationKey"))

        let model = try UISourceScan.code(of: "../DeltiqData/TrainingDay.swift")
        let change = try body("public func changeType(to newType: DayType) {", in: model)
        XCTAssertTrue(change.contains("DefaultDayName.numbered("))
        XCTAssertTrue(change.contains("localizationKey = next.localizationKey"))
    }

    /// Nur der Titel weicht ab: `name` bleibt, damit Verlauf und Rekorde denselben Schluessel behalten.
    func testPlanViewsTitleARestDayPlaceholderAsRestDay() throws {
        let editor = try UISourceScan.code(of: "Workout/DayEditorView.swift")
        XCTAssertTrue(editor.contains(": day.planTitle,"), "Kopfzeile")
        XCTAssertTrue(try body("private var restDayLayout: some View {", in: editor).contains("day.planTitle"))
        XCTAssertTrue(try UISourceScan.code(of: "Workout/PlanEditorView.swift").contains("Text(day.planTitle)"))
        XCTAssertTrue(try UISourceScan.code(of: "DashboardView.swift").contains("let displayName = day.planTitle"))

        let names = try UISourceScan.code(of: "Extensions/TrainingDay+DisplayName.swift")
        let title = try body("public var planTitle: String {", in: names)
        XCTAssertTrue(title.contains("RestDayTitle.replacesPlaceholder("))
        XCTAssertTrue(title.contains("resolveDayLocalizationKey(\"day.restDay.title\")"))

        // Der Verlauf zeigt Trainings: dort darf der Tag nicht "Ruhetag" heissen.
        let history = try UISourceScan.code(of: "Extensions/WorkoutSession+DisplayName.swift")
        XCTAssertTrue(history.contains("return live.displayName"))
    }

    // MARK: - Hilfen

    private func body(_ marker: String, in source: String) throws -> String {
        try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: source), "nicht gefunden: \(marker)")
    }
}
