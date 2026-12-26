#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Zeilen aus Builds ohne `instanceID` (hier auf `nil` gesetzt) bekommen beim App-Start eine Kennung.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class ExerciseInstanceIDBackfillTests: XCTestCase {

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let day: TrainingDay
        let session: WorkoutSession
        let rows: [Exercise]
    }

    /// Alt-Zeilen wie aus Generator und Vorlage: ohne Vorlagen-ID und ohne Kennung.
    private func makeLegacyDay(_ names: [String]) throws -> Fixture {
        let container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let plan = TrainingPlan(name: "Plan", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Tag A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let rows = names.enumerated().map { Exercise(name: $0.element, orderIndex: $0.offset, day: day) }
        for row in rows {
            context.insert(row)
            row.instanceID = nil
        }
        let session = WorkoutSession(startTime: Date(), endTime: Date(), isCompleted: false, day: day)
        context.insert(session)
        try context.save()
        return Fixture(container: container, context: context, day: day, session: session, rows: rows)
    }

    /// Löst auf wie `ActiveWorkoutView` beim Fortsetzen.
    private func resume(_ fixture: Fixture) -> [ResolvedSessionExercise] {
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            XCTFail("Snapshot muss lesbar bleiben")
            return []
        }
        return SessionContentResolver.resolve(
            snapshot: snapshot,
            liveExercises: SessionContentResolver.liveExercises(for: fixture.day, snapshot: snapshot)
        )
    }

    func testBackfillGivesEveryRowWithoutInstanceIDItsOwnAndKeepsExistingOnes() throws {
        let fixture = try makeLegacyDay(["Back Squat", "Bench Press"])
        fixture.rows[1].isArchived = true
        let current = Exercise(name: "Barbell Curl", orderIndex: 2, day: fixture.day)
        fixture.context.insert(current)
        try fixture.context.save()
        let existing = try XCTUnwrap(current.instanceID)

        XCTAssertEqual(ExerciseInstanceIDBackfill.runIfNeeded(in: fixture.context), 2)

        XCTAssertEqual(Set(fixture.rows.compactMap(\.instanceID)).count, 2, "auch archivierte Zeilen, jede mit eigener Kennung")
        XCTAssertEqual(current.instanceID, existing)
        XCTAssertEqual(ExerciseInstanceIDBackfill.runIfNeeded(in: fixture.context), 0, "zweiter Lauf ändert nichts")
    }

    func testTrainingStartedAfterTheBackfillKeepsItsRowsWhenAnEarlierOneIsDeleted() throws {
        let fixture = try makeLegacyDay(["Back Squat", "Bench Press", "Barbell Curl"])
        ExerciseInstanceIDBackfill.runIfNeeded(in: fixture.context)
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: fixture.context))

        // Wie `DayEditorView.commitExerciseDeletion`: Zeile hart löschen, den Rest lückenlos neu nummerieren.
        fixture.context.delete(fixture.rows[0])
        fixture.rows[1].orderIndex = 0
        fixture.rows[2].orderIndex = 1
        try fixture.context.save()

        let resumed = resume(fixture)

        guard resumed.count == 3 else { return XCTFail("kein Eintrag verschwindet still: \(resumed)") }
        XCTAssertNil(resumed[0].exercise, "gelöschte Übung ist nur lesbar")
        XCTAssertTrue(resumed[1].exercise === fixture.rows[1])
        XCTAssertTrue(resumed[2].exercise === fixture.rows[2])
    }

    /// Ein beim Update offenes Training hat Einträge ohne Kennung. Sie lösen weiter über Platz und Name auf.
    func testTrainingOpenDuringTheBackfillStillResolvesAndRecordsSetChanges() throws {
        let fixture = try makeLegacyDay(["Back Squat", "Bench Press"])
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: fixture.context))

        ExerciseInstanceIDBackfill.runIfNeeded(in: fixture.context)
        let resumed = resume(fixture)

        guard resumed.count == 2 else { return XCTFail("beide Einträge bleiben sichtbar: \(resumed)") }
        XCTAssertNil(resumed[1].entry.instanceID, "der Snapshot bleibt unverändert")
        XCTAssertTrue(resumed[0].exercise === fixture.rows[0])
        XCTAssertTrue(resumed[1].exercise === fixture.rows[1])

        fixture.rows[1].sets = 4
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordSetCountChange(
            for: fixture.rows[1], in: fixture.session, context: fixture.context
        ))
        XCTAssertEqual(resume(fixture).map(\.entry.sets), [3, 4])
    }
}
#endif
