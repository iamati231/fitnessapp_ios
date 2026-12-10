#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Austausch einer Uebung im laufenden Workout (`SessionExerciseReplacer`): Archivierung je Scope, Snapshot-Eintrag,
/// Aufloesung nach Wiederaufnahme, Geraete-Ausschluss, unveraenderte Historie/PRs des Originals und all-or-nothing bei
/// einem Fehlschlag. Die reinen Core-Anteile stehen in `ExerciseReplacementTests` (DeltiqCoreTests).
///
/// Container-Lifetime: wie in `TrainingDayContentSnapshotWriterTests` haelt jeder Test seinen `ModelContainer` ueber
/// `Fixture` fuer die gesamte Laufzeit (nie `makeContainer().mainContext` als anonymer Ausdruck).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class SessionExerciseReplacerTests: XCTestCase {

    private enum TestError: Error { case noSnapshot }

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let day: TrainingDay
        let session: WorkoutSession
        let original: Exercise   // "Kniebeuge", Position 0
        let sibling: Exercise    // "Bankdrücken", Position 1
        let profile: UserBodyProfile
    }

    private func makeFixture(isAdHoc: Bool = false) throws -> Fixture {
        let schema = Schema(AppSchema.types)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let plan = TrainingPlan(name: "Beine", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Beine", weekday: 2, type: .legs, plan: plan)
        context.insert(day)
        let original = Exercise(name: "Kniebeuge", sets: 4, repsMin: 6, repsMax: 8, restSeconds: 120, orderIndex: 0, day: day)
        let sibling = Exercise(name: "Bankdrücken", sets: 3, orderIndex: 1, day: day)
        context.insert(original)
        context.insert(sibling)
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 180, profile: .male, environment: .gym
        )
        context.insert(profile)
        let session = WorkoutSession(startTime: Date(), endTime: Date(), isCompleted: false, isAdHoc: isAdHoc, day: day)
        context.insert(session)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: session, in: context))
        return Fixture(
            container: container, context: context, day: day, session: session,
            original: original, sibling: sibling, profile: profile
        )
    }

    private func snapshot(of session: WorkoutSession) throws -> TrainingDayContentSnapshot {
        guard case .available(let snapshot) = session.contentSnapshotState else { throw TestError.noSnapshot }
        return snapshot
    }

    /// Versucht den Tausch des Eintrags an Position 0 (`live` = die Live-Zeile dieses Eintrags, Standard: das Original) gegen
    /// die erste Alternative, die der Dialog anboten wuerde.
    private func attemptSwap(
        _ f: Fixture,
        scope: ExerciseReplacementScope,
        live: Exercise? = nil,
        withProfile: Bool = true
    ) throws -> Exercise? {
        let snapshot = try snapshot(of: f.session)
        let entry = try XCTUnwrap(snapshot.exercises.first { $0.orderIndex == 0 })
        let candidates = ExerciseReplacementAdvisor.candidates(
            replacing: entry.planSpec,
            siblings: snapshot.exercises.filter { $0.orderIndex != 0 }.map(\.planSpec),
            profile: .gymFull,
            excluding: scope.excludedEquipment
        )
        let alternative = try XCTUnwrap(candidates.first, "Vorbedingung: \(entry.nameSnapshot) hat Alternativen")
        return SessionExerciseReplacer.replace(
            entry, liveExercise: live ?? f.original, with: alternative, scope: scope, in: f.session,
            profile: withProfile ? f.profile : nil, context: f.context
        )
    }

    private func swapExercise(_ f: Fixture, scope: ExerciseReplacementScope, live: Exercise? = nil) throws -> Exercise {
        try XCTUnwrap(try attemptSwap(f, scope: scope, live: live), "der Tausch muss gelingen")
    }

    private func resolved(_ f: Fixture) throws -> [ResolvedSessionExercise] {
        let snapshot = try snapshot(of: f.session)
        return SessionContentResolver.resolve(
            snapshot: snapshot, liveExercises: SessionContentResolver.liveExercises(for: f.day, snapshot: snapshot)
        )
    }

    // MARK: - Option 1: nur diese Session

    func testSessionOnlySwapLeavesThePlanAloneAndSwapsTheSessionEntry() throws {
        let f = try makeFixture()
        let replacement = try swapExercise(f, scope: .thisSessionOnly)

        XCTAssertFalse(f.original.isArchived, "der Plan behaelt das Original aktiv")
        XCTAssertTrue(replacement.isArchived, "der Session-Ersatz ist im Plan unsichtbar")
        XCTAssertTrue(replacement.swappedFromOriginal === f.original, "Herkunft bleibt an der archivierten Zeile")
        XCTAssertTrue(f.day.activeExercises.contains { $0 === f.original })
        XCTAssertFalse(f.day.activeExercises.contains { $0 === replacement })

        let snapshot = try snapshot(of: f.session)
        let entry = snapshot.exercises[0]
        XCTAssertEqual(entry.orderIndex, 0, "die Position in der Session bleibt")
        XCTAssertEqual(entry.nameSnapshot, replacement.name)
        XCTAssertEqual(entry.instanceID, replacement.instanceID)
        XCTAssertEqual(entry.replacesInstanceID, f.original.instanceID)
        XCTAssertEqual(entry.sets, 4, "Saetze kommen aus der eingefrorenen Vorgabe")
        XCTAssertEqual(snapshot.exercises[1].nameSnapshot, "Bankdrücken", "die uebrigen Eintraege bleiben")

        // Ohne den Pool-Helfer waere der archivierte Ersatz "entfernt" - mit ihm loest er auch nach Wiederaufnahme live auf.
        let plain = SessionContentResolver.resolve(snapshot: snapshot, liveExercises: f.day.activeExercises)
        guard case .removedFromLiveDay = plain[0] else { return XCTFail("Kontrolle: ohne Pool nicht aufloesbar: \(plain)") }
        let pooled = try resolved(f)
        XCTAssertTrue(pooled[0].exercise === replacement)
        XCTAssertTrue(pooled[1].exercise === f.sibling)
    }

    func testPoolStillHidesArchivedRowsThatBelongToNoReplacement() throws {
        let f = try makeFixture()
        let stranger = Exercise(name: "Archiviert", sets: 3, orderIndex: 5, day: f.day)
        stranger.isArchived = true
        f.context.insert(stranger)

        let pool = SessionContentResolver.liveExercises(for: f.day, snapshot: try snapshot(of: f.session))
        XCTAssertFalse(pool.contains { $0 === stranger }, "Urlaubs-Modus-/Neu-Berechnen-Archive bleiben ausgeblendet wie bisher")
        XCTAssertEqual(pool.count, 2)
    }

    func testSetCountChangeKeepsTheReplacementMarkerSoTheSessionStillResolvesIt() throws {
        let f = try makeFixture()
        let replacement = try swapExercise(f, scope: .thisSessionOnly)
        replacement.sets += 1
        XCTAssertTrue(TrainingDayContentSnapshotWriter.recordSetCountChange(for: replacement, in: f.session, context: f.context))

        let entry = try snapshot(of: f.session).exercises[0]
        XCTAssertEqual(entry.sets, 5)
        XCTAssertEqual(entry.replacesInstanceID, f.original.instanceID, "ohne die Markierung verschwaende der Ersatz nach '+ Satz'")
        XCTAssertTrue(try resolved(f)[0].exercise === replacement)
    }

    // MARK: - Option 2: dauerhaft im Plan

    func testPermanentSwapArchivesTheOriginalAndActivatesTheReplacementWithoutARestoreLink() throws {
        let f = try makeFixture()
        let replacement = try swapExercise(f, scope: .permanentInPlan)

        XCTAssertTrue(f.original.isArchived, "das Original wird archiviert, nie geloescht")
        XCTAssertTrue(f.day.exercises.contains { $0 === f.original })
        XCTAssertFalse(replacement.isArchived)
        XCTAssertNil(replacement.swappedFromOriginal, "kein Restore-Link: ein Umgebungswechsel darf die Entscheidung nicht zuruecknehmen")
        XCTAssertEqual(replacement.orderIndex, f.original.orderIndex)
        XCTAssertEqual(f.day.activeExercises.count, 2)
        XCTAssertTrue(f.day.activeExercises.contains { $0 === replacement })
        XCTAssertTrue(try resolved(f)[0].exercise === replacement)
    }

    func testPermanentSwapSurvivesAnEnvironmentRestore() throws {
        let f = try makeFixture()
        let replacement = try swapExercise(f, scope: .permanentInPlan)

        PlanEnvironmentMigrator.restoreOriginals(plan: try XCTUnwrap(f.day.plan), toEnvironment: .gym, modelContext: f.context)

        XCTAssertFalse(replacement.isArchived, "der Restore darf den dauerhaften Austausch nicht zuruecknehmen")
        XCTAssertTrue(f.original.isArchived)
        XCTAssertTrue(f.day.activeExercises.contains { $0 === replacement })
    }

    func testSwappingASessionOnlyReplacementAgainKeepsExactlyOnePlanRowActive() throws {
        let f = try makeFixture()
        let first = try swapExercise(f, scope: .thisSessionOnly)
        let second = try swapExercise(f, scope: .permanentInPlan, live: first)

        XCTAssertTrue(f.original.isArchived, "archiviert wird die Zeile, die der PLAN traegt - nicht nur die Session-Zeile")
        XCTAssertTrue(first.isArchived)
        XCTAssertFalse(second.isArchived)
        XCTAssertEqual(f.day.activeExercises.count, 2, "genau eine aktive Zeile pro Platz, keine Dublette")
        XCTAssertTrue(f.day.activeExercises.contains { $0 === second })
        XCTAssertEqual(try snapshot(of: f.session).exercises[0].replacesInstanceID, first.instanceID)
        XCTAssertTrue(try resolved(f)[0].exercise === second)
    }

    // MARK: - Option 3: Geraet ausschliessen

    func testExcludeScopeMarksTheEquipmentUnavailableForPlanning() throws {
        let f = try makeFixture()
        XCTAssertEqual(f.profile.equipmentProfile.availability(for: .barbell), .unknown)

        let replacement = try swapExercise(f, scope: .permanentAndExcludeEquipment(.barbell))

        XCTAssertTrue(f.original.isArchived, "Option 3 ersetzt auch dauerhaft im Plan")
        XCTAssertFalse(replacement.isArchived)
        XCTAssertEqual(f.profile.equipmentProfile.availability(for: .barbell), .unavailable)
        let planning = EquipmentPlanningResolver.resolve(
            environment: f.profile.environment, individualProfile: f.profile.equipmentProfile,
            confirmedComplete: f.profile.equipmentProfileConfirmedComplete
        )
        XCTAssertEqual(planning.source, .gymAssumption)
        XCTAssertEqual(planning.effectiveProfile.availability(for: .barbell), .unavailable, "auch unter der Gym-Standardannahme")
        XCTAssertFalse(planning.builderEquipmentPreferences.contains(.barbell))
    }

    func testOptionsOneAndTwoNeverTouchTheEquipmentProfile() throws {
        let f = try makeFixture()
        let before = f.profile.equipmentProfile
        _ = try swapExercise(f, scope: .permanentInPlan)
        XCTAssertEqual(f.profile.equipmentProfile, before)
    }

    // MARK: - Historie und PRs bleiben unangetastet

    func testHistoryAndPersonalRecordsOfTheOriginalStayUntouched() throws {
        let f = try makeFixture()
        let context = f.context
        // Vorgeschichte: eine abgeschlossene Session mit einem Satz am Original samt PR-Zeilen.
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let earlier = WorkoutSession(startTime: weekAgo, endTime: weekAgo.addingTimeInterval(3_600), isCompleted: true, day: f.day)
        context.insert(earlier)
        context.insert(ExerciseLog(setIndex: 0, weight: 100, reps: 5, rir: 2, exercise: f.original, session: earlier))
        try context.save()
        PersonalRecordSync.recordPRs(for: earlier, in: context)
        try context.save()
        let originalName = f.original.name
        func originalRows() throws -> [PersonalRecordEntry] {
            try context.fetch(FetchDescriptor<PersonalRecordEntry>()).filter { $0.exerciseName == originalName }
        }
        let valuesBefore = try originalRows().map(\.value).sorted()

        let replacement = try swapExercise(f, scope: .permanentInPlan)
        let newLog = ExerciseLog(setIndex: 0, weight: 120, reps: 5, rir: 2, exercise: replacement, session: f.session)
        context.insert(newLog)
        f.session.isCompleted = true
        PersonalRecordSync.recordPRs(for: f.session, in: context)
        try context.save()

        XCTAssertEqual(f.original.logs.count, 1, "die Logs des Originals bleiben - der neue Satz haengt am Ersatz")
        XCTAssertEqual(f.original.logs.first?.weight, 100)
        XCTAssertEqual(replacement.logs.count, 1)
        XCTAssertEqual(newLog.exerciseNameSnapshot, replacement.name, "Historie/Stats laufen unter dem Namen des Ersatzes")
        XCTAssertEqual(try originalRows().map(\.value).sorted(), valuesBefore, "PR-Zeilen des Originals unveraendert")
        XCTAssertFalse(try originalRows().contains { $0.session === f.session }, "kein PR des Originals aus dieser Session")
    }

    // MARK: - Abgelehnte Faelle aendern nichts

    func testSwapIsRefusedOnceASetOfThatExerciseIsLoggedAndChangesNothing() throws {
        let f = try makeFixture()
        f.context.insert(ExerciseLog(setIndex: 0, weight: 100, reps: 5, rir: 2, exercise: f.original, session: f.session))
        try f.context.save()
        let jsonBefore = f.session.contentSnapshotJSON

        XCTAssertFalse(SessionExerciseReplacer.canReplace(f.original, in: f.session))
        XCTAssertTrue(SessionExerciseReplacer.canReplace(f.sibling, in: f.session), "andere Uebungen ohne Saetze bleiben tauschbar")
        XCTAssertNil(try attemptSwap(f, scope: .permanentInPlan))
        XCTAssertFalse(f.original.isArchived)
        XCTAssertEqual(f.day.exercises.count, 2)
        XCTAssertEqual(f.session.contentSnapshotJSON, jsonBefore)
    }

    func testSwapIsRefusedForAdHocAndCompletedSessions() throws {
        let adHoc = try makeFixture(isAdHoc: true)
        XCTAssertFalse(SessionExerciseReplacer.canReplace(adHoc.original, in: adHoc.session))
        XCTAssertNil(try attemptSwap(adHoc, scope: .thisSessionOnly))
        XCTAssertEqual(adHoc.day.exercises.count, 2)

        let completed = try makeFixture()
        completed.session.isCompleted = true
        XCTAssertFalse(SessionExerciseReplacer.canReplace(completed.original, in: completed.session))
        XCTAssertNil(try attemptSwap(completed, scope: .thisSessionOnly))
        XCTAssertEqual(completed.day.exercises.count, 2)
    }

    func testExcludeScopeWithoutAProfileSwapsNothing() throws {
        let f = try makeFixture()
        let jsonBefore = f.session.contentSnapshotJSON

        XCTAssertNil(try attemptSwap(f, scope: .permanentAndExcludeEquipment(.barbell), withProfile: false))
        XCTAssertFalse(f.original.isArchived)
        XCTAssertEqual(f.day.exercises.count, 2)
        XCTAssertEqual(f.session.contentSnapshotJSON, jsonBefore)
    }

    /// Scheitert das Schreiben des Snapshots (hier: kein Eintrag an der Position), nimmt der Replacer ALLES zurueck -
    /// Ersatz-Zeile, Archivierung des Originals und Geraete-Ausschluss.
    func testAFailedSnapshotWriteRollsEverythingBack() throws {
        let f = try makeFixture()
        let snapshot = try snapshot(of: f.session)
        let alternative = try XCTUnwrap(
            ExerciseReplacementAdvisor.candidates(
                replacing: snapshot.exercises[0].planSpec, siblings: [], profile: .gymFull, excluding: .barbell
            ).first
        )
        let noSuchEntry = TrainingDayContentSnapshotWriter.snapshotEntry(for: f.original, orderIndex: 99)
        let jsonBefore = f.session.contentSnapshotJSON

        let result = SessionExerciseReplacer.replace(
            noSuchEntry, liveExercise: f.original, with: alternative, scope: .permanentAndExcludeEquipment(.barbell),
            in: f.session, profile: f.profile, context: f.context
        )

        XCTAssertNil(result)
        XCTAssertEqual(f.day.exercises.count, 2, "die angelegte Ersatz-Zeile ist wieder weg")
        XCTAssertFalse(f.original.isArchived)
        XCTAssertEqual(f.profile.equipmentProfile.availability(for: .barbell), .unknown, "der Ausschluss ist zurueckgenommen")
        XCTAssertEqual(f.session.contentSnapshotJSON, jsonBefore)
    }

    // MARK: - Writer-Guards

    func testRecordExerciseReplacedIsRefusedWithoutASuitableEntryOrSession() throws {
        let f = try makeFixture()
        let replacement = Exercise(name: "Beinpresse", sets: 3, orderIndex: 0, day: f.day)
        let jsonBefore = f.session.contentSnapshotJSON

        XCTAssertFalse(
            TrainingDayContentSnapshotWriter.recordExerciseReplaced(atOrderIndex: 7, with: replacement, in: f.session, context: f.context),
            "kein Eintrag an dieser Position"
        )
        XCTAssertEqual(f.session.contentSnapshotJSON, jsonBefore)

        let adHoc = try makeFixture(isAdHoc: true)
        XCTAssertFalse(
            TrainingDayContentSnapshotWriter.recordExerciseReplaced(atOrderIndex: 0, with: replacement, in: adHoc.session, context: adHoc.context)
        )

        f.session.isCompleted = true
        XCTAssertFalse(
            TrainingDayContentSnapshotWriter.recordExerciseReplaced(atOrderIndex: 0, with: replacement, in: f.session, context: f.context),
            "ein abgeschlossener Snapshot bleibt eingefroren"
        )
        XCTAssertEqual(f.session.contentSnapshotJSON, jsonBefore)
    }
}
#endif
