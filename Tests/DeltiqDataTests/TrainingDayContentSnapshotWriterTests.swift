#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// P8-Vorbereitung, Paket B (`docs/P8_STUFE2_VERSIONIERUNG_PLAN.md`):
/// `WorkoutSession.contentSnapshotJSON` + `TrainingDayContentSnapshotWriter`.
/// Deckt die vom Auftrag benannten Kategorien ab: Roundtrip durch
/// SwiftData, Session-Isolation, Löschverhalten, Schutz vor Überschreiben
/// eines abgeschlossenen Snapshots.
///
/// **Container-Lifetime ist kein Implementierungsdetail, sondern Teil des
/// Testvertrags:** jeder Test hält seinen `ModelContainer` in einer
/// benannten `let`-Variable für die gesamte Testlaufzeit (über `Fixture`
/// bzw. direkt im Testkörper) — NIE `try makeContainer().mainContext` als
/// anonymen Ausdruck. Ein früherer Fassung dieser Datei nutzte genau dieses
/// Muster und stürzte auf Apple-CI reproduzierbar mit Signal 5 ab
/// (SwiftData-interner Precondition-Trap, `_SD_get_current_context_tsd`
/// lieferte `nil`); ein gezielter Kontrolltest (`ModelContainer` per
/// `withExtendedLifetime` gehalten) lief im selben CI-Lauf fehlerfrei
/// durch, während alle acht Tests mit dem alten Muster weiterhin
/// abstürzten — ein vorzeitig deallozierter `ModelContainer` ist die am
/// besten belegte Erklärung. Siehe docs/P8_STUFE2_VERSIONIERUNG_PLAN.md,
/// Abschnitt "Ergebnis Paket A+B", für die volle Diagnose-Historie.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class TrainingDayContentSnapshotWriterTests: XCTestCase {

    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private func d(_ year: Int, _ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    // MARK: - Fixture
    //
    // Hält den `ModelContainer` als eigenes Feld (nicht nur den daraus
    // gezogenen `ModelContext`) — siehe Typ-Dokumentation oben. Solange ein
    // `Fixture`-Wert lebt, lebt sein Container mit.

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let plan: TrainingPlan
        let day: TrainingDay
        let session: WorkoutSession
    }

    @discardableResult
    private func makeFixture(
        isCompleted: Bool = false,
        exerciseCount: Int = 2
    ) throws -> Fixture {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "Push A", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        for i in 0..<exerciseCount {
            let exercise = Exercise(
                name: i == 0 ? "Bench Press" : "Kurzhantel-Rudern",
                exerciseTemplateID: UUID(), orderIndex: i, day: day
            )
            context.insert(exercise)
        }
        let session = WorkoutSession(
            startTime: d(2024, 1, 2), endTime: d(2024, 1, 2).addingTimeInterval(3600),
            durationMinutes: 60, exerciseCount: exerciseCount, isCompleted: isCompleted, day: day
        )
        context.insert(session)
        return Fixture(container: container, context: context, plan: plan, day: day, session: session)
    }

    // MARK: - Roundtrip durch SwiftData

    func testCaptureStoresAReadableSnapshotMatchingTheLiveDayAtCaptureTime() throws {
        let fixture = try makeFixture()
        let context = fixture.context
        try context.save()

        XCTAssertEqual(fixture.session.contentSnapshotState, .notCaptured, "vor dem ersten capture gibt es noch keinen Snapshot")

        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("nach capture muss ein lesbarer Snapshot vorliegen: \(fixture.session.contentSnapshotState)")
        }
        XCTAssertEqual(snapshot.exercises.count, 2)
        XCTAssertEqual(snapshot.exercises.map(\.nameSnapshot), ["Bench Press", "Kurzhantel-Rudern"])
        XCTAssertEqual(snapshot.dayNameSnapshot, "Push A")
        XCTAssertNotNil(fixture.session.contentSnapshotCapturedAt)
    }

    func testCaptureOnASessionWithoutADayDoesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let session = WorkoutSession(
            startTime: d(2024, 1, 2), endTime: d(2024, 1, 2).addingTimeInterval(1800),
            durationMinutes: 30, exerciseCount: 0, isCompleted: true, isAdHoc: true
        )
        context.insert(session)
        try context.save()

        XCTAssertFalse(TrainingDayContentSnapshotWriter.capture(for: session, in: context))
        XCTAssertEqual(session.contentSnapshotState, .notCaptured)
        XCTAssertNil(session.contentSnapshotCapturedAt)
    }

    func testCaptureOnADayWithNoActiveExercisesYieldsAValidEmptySnapshotNotAnError() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        try fixture.context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: fixture.context))
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("eine leere Übungsliste ist gültig, kein Fehler: \(fixture.session.contentSnapshotState)")
        }
        XCTAssertTrue(snapshot.exercises.isEmpty)
    }

    // MARK: - Session-Isolation

    func testTwoSessionsGetIndependentSnapshotsNeitherAffectsTheOther() throws {
        let fixtureA = try makeFixture(exerciseCount: 1)
        let fixtureB = try makeFixture(exerciseCount: 3)
        try fixtureA.context.save()
        try fixtureB.context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixtureA.session, in: fixtureA.context))
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixtureB.session, in: fixtureB.context))

        guard case .available(let snapshotA) = fixtureA.session.contentSnapshotState,
              case .available(let snapshotB) = fixtureB.session.contentSnapshotState else {
            return XCTFail("beide Sessions müssen unabhängig voneinander lesbare Snapshots haben")
        }
        XCTAssertEqual(snapshotA.exercises.count, 1)
        XCTAssertEqual(snapshotB.exercises.count, 3, "Bs Snapshot darf nicht von As Inhalt beeinflusst sein")
    }

    // MARK: - Schutz vor Überschreiben eines abgeschlossenen Snapshots

    func testCaptureAfterCompletionIsRejectedAndLeavesTheFrozenSnapshotUnchanged() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))
        guard case .available(let originalSnapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Erst-Aufnahme muss gelingen")
        }
        XCTAssertEqual(originalSnapshot.exercises.count, 1)

        // Session abschließen - der Snapshot ist ab jetzt eingefroren.
        fixture.session.isCompleted = true

        // Tag nachträglich ändern (z.B. über einen DayEditorView-Äquivalent-
        // Pfad): eine dritte Übung hinzufügen.
        let extra = Exercise(name: "Zusatzübung", exerciseTemplateID: UUID(), orderIndex: 5, day: fixture.day)
        context.insert(extra)
        try context.save()

        let captureAfterCompletionSucceeded = TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context)
        XCTAssertFalse(captureAfterCompletionSucceeded, "ein Schreibversuch nach Abschluss darf nicht gelingen")

        guard case .available(let afterAttempt) = fixture.session.contentSnapshotState else {
            return XCTFail("der eingefrorene Snapshot muss weiterhin lesbar bleiben")
        }
        XCTAssertEqual(afterAttempt, originalSnapshot, "der eingefrorene Snapshot darf sich durch den Versuch nicht verändert haben")
        XCTAssertEqual(afterAttempt.exercises.count, 1, "die nachträglich hinzugefügte Übung darf NICHT im Snapshot auftauchen")
    }

    // MARK: - Löschverhalten

    func testDeletingTheDayLeavesTheSnapshotFullyReadableWithNoGuessedPlanLink() throws {
        let fixture = try makeFixture(exerciseCount: 2)
        let context = fixture.context
        try context.save()
        TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context)
        fixture.session.isCompleted = true
        try context.save()

        context.delete(fixture.day)
        try context.save()

        XCTAssertNil(fixture.session.day, "die Plan-/Tag-Zuordnung fehlt danach ausdrücklich (nullify)")
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("der Inhalts-Snapshot muss das Löschen des Tages unbeschadet überstehen")
        }
        XCTAssertEqual(snapshot.exercises.count, 2, "der historische Inhalt bleibt vollständig erhalten")
    }

    func testDeletingTheSessionRemovesItsSnapshotToo() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context)
        try context.save()

        let sessionCountBefore = try context.fetchCount(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(sessionCountBefore, 1)

        context.delete(fixture.session)
        try context.save()

        let sessionCountAfter = try context.fetchCount(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(sessionCountAfter, 0, "der Snapshot ist ein Feld der Session und verschwindet automatisch mit ihr")
    }

    // MARK: - Lebenszyklus: niemals erneut aus dem Live-Tag lesen

    /// P8 Stufe-2, Vertragspunkt 1: ein zweiter `capture`-Aufruf auf einer
    /// bereits erfassten, noch offenen Session (z. B. versehentlich bei
    /// Wiederaufnahme) darf den bestehenden Snapshot NICHT durch den dann
    /// aktuellen Live-Tag ersetzen — auch nicht, wenn der Tag zwischendurch
    /// extern verändert wurde.
    func testCaptureNeverOverwritesAnAlreadyCapturedSnapshotEvenAfterExternalDayChange() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))
        guard case .available(let originalSnapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Erst-Aufnahme muss gelingen")
        }
        XCTAssertEqual(originalSnapshot.exercises.count, 1)

        // Externe Änderung am (noch offenen) Tag, z.B. ein Equipment-Swap.
        let externallyAdded = Exercise(name: "Extern hinzugefügt", exerciseTemplateID: UUID(), orderIndex: 9, day: fixture.day)
        context.insert(externallyAdded)
        try context.save()

        let secondCaptureSucceeded = TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context)
        XCTAssertFalse(secondCaptureSucceeded, "ein zweiter capture-Aufruf auf einer bereits erfassten Session ist ein No-Op")

        guard case .available(let afterSecondCall) = fixture.session.contentSnapshotState else {
            return XCTFail("der bestehende Snapshot muss weiterhin lesbar bleiben")
        }
        XCTAssertEqual(afterSecondCall, originalSnapshot, "der Stand darf sich durch den zweiten Aufruf nicht verändert haben")
        XCTAssertEqual(afterSecondCall.exercises.count, 1, "die extern hinzugefügte Übung darf NICHT übernommen werden")
    }

    // MARK: - Explizite In-Session-Änderung (Ad-hoc)

    func testRecordAdHocExerciseAddedAppendsOnlyTheGivenExerciseNotAnyExternalChange() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        // Simuliert eine Mutation am Tag, die NICHT über den Ad-hoc-Writer-
        // Pfad lief (darf trotzdem nicht in den Snapshot einsickern).
        let bypassed = Exercise(name: "Bypass", exerciseTemplateID: UUID(), orderIndex: 0, day: fixture.day)
        context.insert(bypassed)

        let explicit = Exercise(name: "Kurzhantel-Curls", exerciseTemplateID: UUID(), orderIndex: 1, day: fixture.day)
        context.insert(explicit)
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(explicit, to: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.count, 1, "nur die EXPLIZIT übergebene Übung darf aufgenommen werden")
        XCTAssertEqual(snapshot.exercises.first?.nameSnapshot, "Kurzhantel-Curls")
    }

    func testRecordAdHocExerciseRemovedRemovesExactlyTheMatchingEntryEvenWithDuplicateNames() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let templateID = UUID()
        let first = Exercise(name: "Bench Press", exerciseTemplateID: templateID, orderIndex: 0, day: fixture.day)
        let second = Exercise(name: "Bench Press", exerciseTemplateID: templateID, orderIndex: 1, day: fixture.day)
        context.insert(first)
        context.insert(second)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(first, to: fixture.session, in: context))
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(second, to: fixture.session, in: context))

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseRemoved(first, from: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.count, 1, "nur der erste, namensgleiche Eintrag darf entfernt werden")
        XCTAssertEqual(snapshot.exercises.first?.orderIndex, 1, "der zweite (ebenfalls 'Bankdrücken') bleibt erhalten")
    }

    /// Audit S5-05: zwei Uebungen mit derselben Positionsnummer (Bestand) duerfen beim
    /// Entfernen nicht beide aus dem Snapshot fallen.
    func testRemovingOneOfTwoExercisesWithTheSameOrderIndexKeepsTheOther() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let first = Exercise(name: "Bench Press", orderIndex: 1, day: fixture.day)
        let second = Exercise(name: "Squat", orderIndex: 1, day: fixture.day)
        context.insert(first)
        context.insert(second)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(first, to: fixture.session, in: context))
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(second, to: fixture.session, in: context))

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseRemoved(first, from: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.map(\.instanceID), [second.instanceID])
    }

    /// Nach einem Backup-Restore traegt der Snapshot noch die alten Kennungen.
    func testRemovingAfterARestoreFallsBackToTemplateAndPosition() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let templateID = UUID()
        let exercise = Exercise(name: "Bench Press", exerciseTemplateID: templateID, orderIndex: 0, day: fixture.day)
        context.insert(exercise)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: fixture.session, in: context))

        exercise.instanceID = UUID()
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseRemoved(exercise, from: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertTrue(snapshot.exercises.isEmpty)
    }

    /// Nach einem Backup-Restore traegt der Snapshot noch die alten Kennungen.
    func testRecordSetCountChangeAfterARestoreFallsBackToTemplateAndPosition() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let exercise = fixture.day.activeExercises[0]
        exercise.instanceID = UUID()
        exercise.sets += 1
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordSetCountChange(for: exercise, in: fixture.session, context: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.first?.sets, exercise.sets)
    }

    func testRecordAdHocExerciseEditedAfterARestoreFallsBackToTemplateAndPosition() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let exercise = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), sets: 3, orderIndex: 0, day: fixture.day)
        context.insert(exercise)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: fixture.session, in: context))

        exercise.instanceID = UUID()
        exercise.sets = 5
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseEdited(exercise, within: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.map(\.sets), [5])
        XCTAssertEqual(snapshot.exercises.map(\.instanceID), [exercise.instanceID])
    }

    /// Altbestand ohne Kennung: allein die Position, auch wenn die Vorlage seither neu zugeordnet wurde.
    func testRemovingAnExerciseWithoutInstanceIDMatchesByPosition() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let exercise = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), orderIndex: 0, day: fixture.day)
        exercise.instanceID = nil
        context.insert(exercise)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: fixture.session, in: context))

        exercise.exerciseTemplateID = UUID()
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseRemoved(exercise, from: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertTrue(snapshot.exercises.isEmpty)
    }

    /// Audit S5-05: nach dem Entfernen aus der Mitte ist die Anzahl keine freie Nummer.
    func testNextOrderIndexSkipsNumbersThatAreTaken() throws {
        let fixture = try makeFixture(exerciseCount: 2)
        let context = fixture.context
        context.delete(try XCTUnwrap(fixture.day.exercises.first { $0.orderIndex == 0 }))
        try context.save()

        XCTAssertEqual(fixture.day.nextOrderIndex(), 2)
        XCTAssertEqual(fixture.day.nextOrderIndex(alsoUsed: [4]), 5)
    }

    // MARK: - Explizite In-Session-Änderung ("+ Satz" auf der Karte, JEDE Session)

    /// Anders als `recordAdHocExercise*` gilt `recordSetCountChange` auch
    /// für reguläre (nicht ad-hoc) Plan-Sessions — die "+ Satz"-Aktion
    /// existiert nur als Steuerelement der laufenden Session selbst.
    func testRecordSetCountChangeUpdatesOnlySetsEvenForARegularPlanSession() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let exercise = fixture.day.activeExercises[0]
        exercise.sets += 1
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordSetCountChange(for: exercise, in: fixture.session, context: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.first?.sets, exercise.sets, "die '+ Satz'-Aktion muss sich im Snapshot niederschlagen, auch bei einer regulären Plan-Session")
    }

    /// Chirurgisch heißt: NUR `sets` wird übernommen. Ein zwischenzeitlich
    /// auf einem ANDEREN Weg (DayEditorView) verändertes Feld derselben
    /// Übung darf NICHT huckepack mit einsickern.
    func testRecordSetCountChangeDoesNotAbsorbOtherFieldsChangedExternallyInTheMeantime() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let exercise = fixture.day.activeExercises[0]
        let originalRepsMin = exercise.repsMin
        exercise.sets += 1
        exercise.repsMin = originalRepsMin + 10 // simuliert eine EXTERNE Änderung desselben Objekts
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordSetCountChange(for: exercise, in: fixture.session, context: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.first?.sets, exercise.sets, "sets wird übernommen")
        XCTAssertEqual(snapshot.exercises.first?.repsMin, originalRepsMin, "repsMin darf NICHT huckepack mit übernommen werden")
    }

    func testRecordSetCountChangeRejectedAfterCompletion() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))
        let exercise = fixture.day.activeExercises[0]
        let originalSets = exercise.sets

        fixture.session.isCompleted = true
        exercise.sets += 5
        try context.save()

        XCTAssertFalse(TrainingDayContentSnapshotWriter.recordSetCountChange(for: exercise, in: fixture.session, context: context))
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("eingefrorener Snapshot muss lesbar bleiben")
        }
        XCTAssertEqual(snapshot.exercises.first?.sets, originalSets, "der eingefrorene Stand bleibt nach Abschluss unveränderlich")
    }

    func testRecordSetCountChangeRejectedWhenNoSnapshotWasEverCaptured() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        // Bewusst KEIN capture()-Aufruf.
        let exercise = fixture.day.activeExercises[0]
        exercise.sets += 1
        try context.save()

        XCTAssertFalse(
            TrainingDayContentSnapshotWriter.recordSetCountChange(for: exercise, in: fixture.session, context: context),
            "ohne vorherige Erst-Aufnahme darf kein Snapshot nachträglich erfunden werden"
        )
        XCTAssertEqual(fixture.session.contentSnapshotState, .notCaptured)
    }

    // MARK: - Explizite In-Session-Änderung (Ad-hoc, Bearbeiten einer bestehenden Übung)

    func testRecordAdHocExerciseEditedUpdatesOnlyTheMatchingEntry() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let first = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), sets: 3, repsMin: 8, repsMax: 12, orderIndex: 0, day: fixture.day)
        let second = Exercise(name: "Kurzhantel-Rudern", exerciseTemplateID: UUID(), sets: 3, repsMin: 8, repsMax: 12, orderIndex: 1, day: fixture.day)
        context.insert(first)
        context.insert(second)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(first, to: fixture.session, in: context))
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(second, to: fixture.session, in: context))

        // "Ausdrücklich innerhalb der Session" bearbeitet (ExerciseEditorView via ActiveWorkoutView).
        first.sets = 5
        first.repsMin = 4
        first.repsMax = 6
        try context.save()

        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseEdited(first, within: fixture.session, in: context))

        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.count, 2, "Edit darf weder Einträge hinzufügen noch entfernen")
        let editedEntry = snapshot.exercises.first { $0.nameSnapshot == "Bench Press" }
        XCTAssertEqual(editedEntry?.sets, 5, "die bearbeitete Übung muss ihre neuen Zielwerte im Snapshot tragen")
        XCTAssertEqual(editedEntry?.repsMin, 4)
        let untouchedEntry = snapshot.exercises.first { $0.nameSnapshot == "Kurzhantel-Rudern" }
        XCTAssertEqual(untouchedEntry?.sets, 3, "die NICHT bearbeitete Übung darf unverändert bleiben")
    }

    func testRecordAdHocExerciseEditedRejectedForNonAdHocSession() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let exercise = fixture.day.activeExercises[0]
        exercise.sets = 99
        try context.save()

        XCTAssertFalse(
            TrainingDayContentSnapshotWriter.recordAdHocExerciseEdited(exercise, within: fixture.session, in: context),
            "eine Plan-Session hat kein ihr allein gehörendes Tag — ein Edit darf hier nicht in den Snapshot einsickern"
        )
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertNotEqual(snapshot.exercises.first?.sets, 99, "die Ablehnung darf den Snapshot nicht verändert haben")
    }

    func testRecordAdHocExerciseEditedRejectedAfterCompletion() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let exercise = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), sets: 3, orderIndex: 0, day: fixture.day)
        context.insert(exercise)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: fixture.session, in: context))

        fixture.session.isCompleted = true
        exercise.sets = 20
        try context.save()

        XCTAssertFalse(TrainingDayContentSnapshotWriter.recordAdHocExerciseEdited(exercise, within: fixture.session, in: context))
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("eingefrorener Snapshot muss lesbar bleiben")
        }
        XCTAssertEqual(snapshot.exercises.first?.sets, 3, "der eingefrorene Stand bleibt nach Abschluss unveränderlich")
    }

    func testRecordAdHocExerciseRejectedForNonAdHocSession() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))

        let extra = Exercise(name: "Zusatz", exerciseTemplateID: UUID(), orderIndex: 5, day: fixture.day)
        context.insert(extra)
        try context.save()

        XCTAssertFalse(
            TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(extra, to: fixture.session, in: context),
            "eine Plan-Session hat kein ihr allein gehörendes Tag — recordAdHocExercise* darf hier nichts tun"
        )
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("Snapshot muss weiterhin lesbar sein")
        }
        XCTAssertEqual(snapshot.exercises.count, 1, "unverändert gegenüber der Erst-Aufnahme")
    }

    func testRecordAdHocExerciseRejectedWhenNoSnapshotWasEverCaptured() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        // Bewusst KEIN capture()-Aufruf.

        let exercise = Exercise(name: "Erste Übung", exerciseTemplateID: UUID(), orderIndex: 0, day: fixture.day)
        context.insert(exercise)
        try context.save()

        XCTAssertFalse(
            TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: fixture.session, in: context),
            "ohne vorherige Erst-Aufnahme darf kein Snapshot nachträglich erfunden werden"
        )
        XCTAssertEqual(fixture.session.contentSnapshotState, .notCaptured)
    }

    func testRecordAdHocExerciseRejectedAfterCompletion() throws {
        let fixture = try makeFixture(exerciseCount: 0)
        fixture.session.isAdHoc = true
        let context = fixture.context
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context))
        fixture.session.isCompleted = true

        let exercise = Exercise(name: "Zu spät", exerciseTemplateID: UUID(), orderIndex: 0, day: fixture.day)
        context.insert(exercise)
        try context.save()

        XCTAssertFalse(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: fixture.session, in: context))
        guard case .available(let snapshot) = fixture.session.contentSnapshotState else {
            return XCTFail("eingefrorener Snapshot muss lesbar bleiben")
        }
        XCTAssertTrue(snapshot.exercises.isEmpty, "der eingefrorene (leere) Stand bleibt unverändert")
    }

    // MARK: - Beschädigter / nicht unterstützter Snapshot (nie stillschweigend durch Live-Inhalt ersetzt)

    func testCorruptedStoredJSONSurfacesAsUnreadableNeverSilentlyReplacedByLiveContent() throws {
        let fixture = try makeFixture(exerciseCount: 1)
        let context = fixture.context
        try context.save()
        TrainingDayContentSnapshotWriter.capture(for: fixture.session, in: context)
        try context.save()

        // Simuliert Store-Korruption.
        fixture.session.contentSnapshotJSON = "{ kaputt"

        guard case .unreadable(.corrupted) = fixture.session.contentSnapshotState else {
            return XCTFail("beschädigtes JSON muss als .unreadable(.corrupted) sichtbar werden: \(fixture.session.contentSnapshotState)")
        }
    }

    // MARK: - Echte Persistenz (Store-Neuöffnung, nicht nur In-Memory-Retention)

    /// Jeder andere Test in dieser Datei nutzt `isStoredInMemoryOnly: true`
    /// — ein zweiter Lesezugriff innerhalb desselben Tests würde also auch
    /// dann grün sein, wenn der Snapshot nur im Objektgraphen desselben
    /// Prozesses lebte, nie wirklich auf Platte geschrieben wurde. Dieser
    /// Test schreibt stattdessen in einen ECHTEN, dateibasierten Store,
    /// lässt den schreibenden Container komplett aus dem Scope laufen
    /// (`do`-Block) und öffnet danach einen VÖLLIG NEUEN Container auf
    /// dieselbe Datei — das einzige, was einen App-Neustart ehrlich
    /// nachbildet.
    func testSnapshotSurvivesARealStoreCloseAndReopenNotJustInMemoryRetention() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("p8-snapshot-persistence-\(UUID().uuidString)")
            .appendingPathExtension("store")
        defer {
            try? FileManager.default.removeItem(at: storeURL)
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("shm"))
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("wal"))
        }

        // Schreibphase: eigener Scope, Container fällt danach weg.
        do {
            let schema = Schema(AppSchema.types)
            let config = ModelConfiguration(url: storeURL)
            let container = try ModelContainer(for: schema, configurations: config)
            let context = container.mainContext

            let plan = TrainingPlan(name: "Push A", programType: "custom", isActive: true)
            context.insert(plan)
            let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
            context.insert(day)
            let exercise = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), orderIndex: 0, day: day)
            context.insert(exercise)
            let session = WorkoutSession(
                startTime: d(2024, 1, 2), endTime: d(2024, 1, 2).addingTimeInterval(3600),
                durationMinutes: 60, exerciseCount: 1, isCompleted: false, day: day
            )
            context.insert(session)
            try context.save()

            XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: session, in: context))
            try context.save()
        }

        // Lesephase: neuer Prozess-Zustand simuliert — frischer Container,
        // dieselbe Datei-URL, keine gemeinsame Objektidentität mit oben.
        let schema = Schema(AppSchema.types)
        let reopenConfig = ModelConfiguration(url: storeURL)
        let reopenedContainer = try ModelContainer(for: schema, configurations: reopenConfig)
        let reopenedContext = reopenedContainer.mainContext

        let sessions = try reopenedContext.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(sessions.count, 1)
        guard case .available(let snapshot) = sessions.first?.contentSnapshotState else {
            return XCTFail("der Snapshot muss einen echten Store-Neustart überstehen, nicht nur In-Memory-Retention: \(String(describing: sessions.first?.contentSnapshotState))")
        }
        XCTAssertEqual(snapshot.exercises.count, 1)
        XCTAssertEqual(snapshot.exercises.first?.nameSnapshot, "Bench Press")
    }

    // MARK: - Geräteabnahme-Befund (Stufe-2-Abnahme, Block C): expliziter Save

    /// Anders als der obige Store-Neuöffnungstest ruft dieser Test NACH dem
    /// Writer-Aufruf bewusst KEIN `context.save()` mehr auf — genau das
    /// maskierte den Bug bisher: der vorige Test speicherte selbst direkt
    /// nach `capture(...)` und bewies damit nur, dass EIN `save()` irgendwo
    /// zwischen Schreiben und Store-Neuöffnung ausreicht, nicht dass
    /// `capture` selbst persistiert. Ein echter TestingBot-Gerätetest hat
    /// gezeigt, dass ein App-Kaltstart kurz nach einem Ad-hoc-Edit die
    /// Änderung verliert — dieser Test bildet exakt diese Lücke nach:
    /// Writer-Aufruf, SOFORT Container-Ende (kein weiterer Save, keine
    /// weitere UI-Interaktion, die SwiftDatas impliziten Autosave ausgelöst
    /// haben könnte), dann Store-Neuöffnung.
    func testCapturePersistsWithoutAnyAdditionalCallerSave() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("p8-capture-explicit-save-\(UUID().uuidString)")
            .appendingPathExtension("store")
        defer {
            try? FileManager.default.removeItem(at: storeURL)
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("shm"))
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("wal"))
        }

        do {
            let schema = Schema(AppSchema.types)
            let config = ModelConfiguration(url: storeURL)
            let container = try ModelContainer(for: schema, configurations: config)
            let context = container.mainContext

            let plan = TrainingPlan(name: "Push A", programType: "custom", isActive: true)
            context.insert(plan)
            let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
            context.insert(day)
            let exercise = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), orderIndex: 0, day: day)
            context.insert(exercise)
            let session = WorkoutSession(
                startTime: d(2024, 1, 2), endTime: d(2024, 1, 2).addingTimeInterval(3600),
                durationMinutes: 60, exerciseCount: 1, isCompleted: false, day: day
            )
            context.insert(session)
            try context.save()   // Setup-Save, nicht Teil der eigentlichen Prüfung.

            // KEIN `try context.save()` danach — `capture` muss selbst speichern.
            XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: session, in: context))
        }

        let schema = Schema(AppSchema.types)
        let reopenedContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let sessions = try reopenedContainer.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        guard case .available = sessions.first?.contentSnapshotState else {
            return XCTFail("capture() muss ohne zusätzlichen Aufrufer-Save persistieren: \(String(describing: sessions.first?.contentSnapshotState))")
        }
    }

    /// Reproduziert den konkreten Gerätebefund: Ad-hoc-Edit nach echtem
    /// App-Kaltstart verloren, weil `recordAdHocExerciseEdited` nicht
    /// selbst speicherte.
    func testRecordAdHocExerciseEditedPersistsWithoutAnyAdditionalCallerSave() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("p8-adhoc-edit-explicit-save-\(UUID().uuidString)")
            .appendingPathExtension("store")
        defer {
            try? FileManager.default.removeItem(at: storeURL)
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("shm"))
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("wal"))
        }

        do {
            let schema = Schema(AppSchema.types)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
            let context = container.mainContext

            let plan = TrainingPlan(name: "Ad-hoc", programType: "custom", isActive: true)
            context.insert(plan)
            let day = TrainingDay(name: "Ad-hoc", weekday: 2, type: .custom, plan: plan)
            context.insert(day)
            let session = WorkoutSession(
                startTime: d(2024, 1, 2), endTime: d(2024, 1, 2).addingTimeInterval(3600),
                durationMinutes: 0, exerciseCount: 0, isCompleted: false, isAdHoc: true, day: day
            )
            context.insert(session)
            try context.save()
            XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: session, in: context))

            let exercise = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), sets: 3, repsMin: 8, repsMax: 12, orderIndex: 0, day: day)
            context.insert(exercise)
            try context.save()
            XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: session, in: context))

            // Ausdrücklich innerhalb der Session bearbeitet (Ad-hoc-Editor).
            exercise.repsMin = 11
            exercise.repsMax = 12
            try context.save()   // Setup-Save der Live-Exercise, nicht des Snapshots.

            // KEIN weiterer `context.save()` nach diesem Aufruf.
            XCTAssertTrue(TrainingDayContentSnapshotWriter.recordAdHocExerciseEdited(exercise, within: session, in: context))
        }

        let schema = Schema(AppSchema.types)
        let reopenedContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let sessions = try reopenedContainer.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        guard case .available(let snapshot) = sessions.first?.contentSnapshotState else {
            return XCTFail("der Snapshot selbst muss den Store-Neustart überstehen: \(String(describing: sessions.first?.contentSnapshotState))")
        }
        XCTAssertEqual(
            snapshot.exercises.first?.repsMin, 11,
            "das Ad-hoc-Edit muss ohne zusätzlichen Aufrufer-Save persistieren, nicht erst beim naechsten impliziten Autosave"
        )
    }

    /// Reproduziert denselben Gerätebefund für die "+ Satz"-Aktion.
    func testRecordSetCountChangePersistsWithoutAnyAdditionalCallerSave() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("p8-setcount-explicit-save-\(UUID().uuidString)")
            .appendingPathExtension("store")
        defer {
            try? FileManager.default.removeItem(at: storeURL)
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("shm"))
            try? FileManager.default.removeItem(at: storeURL.appendingPathExtension("wal"))
        }

        do {
            let schema = Schema(AppSchema.types)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
            let context = container.mainContext

            let plan = TrainingPlan(name: "Push A", programType: "custom", isActive: true)
            context.insert(plan)
            let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
            context.insert(day)
            let exercise = Exercise(name: "Bench Press", exerciseTemplateID: UUID(), sets: 3, orderIndex: 0, day: day)
            context.insert(exercise)
            let session = WorkoutSession(
                startTime: d(2024, 1, 2), endTime: d(2024, 1, 2).addingTimeInterval(3600),
                durationMinutes: 60, exerciseCount: 1, isCompleted: false, day: day
            )
            context.insert(session)
            try context.save()
            XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: session, in: context))

            // "+ Satz"-Kartenaktion: Live-Feld UND Snapshot-Update.
            exercise.sets = 4
            try context.save()   // Setup-Save der Live-Exercise, nicht des Snapshots.

            // KEIN weiterer `context.save()` nach diesem Aufruf.
            XCTAssertTrue(TrainingDayContentSnapshotWriter.recordSetCountChange(for: exercise, in: session, context: context))
        }

        let schema = Schema(AppSchema.types)
        let reopenedContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let sessions = try reopenedContainer.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        guard case .available(let snapshot) = sessions.first?.contentSnapshotState else {
            return XCTFail("der Snapshot selbst muss den Store-Neustart überstehen: \(String(describing: sessions.first?.contentSnapshotState))")
        }
        XCTAssertEqual(
            snapshot.exercises.first?.sets, 4,
            "die '+ Satz'-Aenderung muss ohne zusätzlichen Aufrufer-Save persistieren, nicht erst beim naechsten impliziten Autosave"
        )
    }
}
#endif
