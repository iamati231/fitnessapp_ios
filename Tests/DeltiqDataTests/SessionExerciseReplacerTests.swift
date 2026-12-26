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

    /// Versucht den Tausch des Eintrags an `position` (0 = Original, 1 = Nachbar; `live` = die Live-Zeile dieses Eintrags,
    /// Standard: die Fixture-Zeile dieser Position) gegen die erste passende Alternative, die der Dialog anboten wuerde.
    private func attemptSwap(
        _ f: Fixture,
        scope: ExerciseReplacementScope,
        position: Int = 0,
        live: Exercise? = nil,
        withProfile: Bool = true,
        where isSuitable: (ExerciseTemplateSpec) -> Bool = { _ in true }
    ) throws -> Exercise? {
        let snapshot = try snapshot(of: f.session)
        let entry = try XCTUnwrap(snapshot.exercises.first { $0.orderIndex == position })
        let candidates = ExerciseReplacementAdvisor.candidates(
            replacing: entry.planSpec,
            siblings: snapshot.exercises.filter { $0.orderIndex != position }.map(\.planSpec),
            profile: .gymFull,
            excluding: scope.excludedEquipment
        )
        let alternative = try XCTUnwrap(candidates.first(where: isSuitable), "Vorbedingung: \(entry.nameSnapshot) hat Alternativen")
        return SessionExerciseReplacer.replace(
            entry, liveExercise: live ?? (position == 0 ? f.original : f.sibling), with: alternative, scope: scope,
            in: f.session, profile: withProfile ? f.profile : nil, context: f.context
        )
    }

    private func swapExercise(
        _ f: Fixture,
        scope: ExerciseReplacementScope,
        position: Int = 0,
        live: Exercise? = nil,
        where isSuitable: (ExerciseTemplateSpec) -> Bool = { _ in true }
    ) throws -> Exercise {
        try XCTUnwrap(try attemptSwap(f, scope: scope, position: position, live: live, where: isSuitable), "der Tausch muss gelingen")
    }

    /// Eigene, leere UserDefaults-Suite fuer `ProgressionApplicator` (nie `.standard`: der Zeitstempel einer
    /// Absenz-Reduktion des Entwicklers wuerde sonst das Ergebnis veraendern).
    private func makeDefaults() -> UserDefaults {
        let suite = "SessionExerciseReplacerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    /// Die erste Alternative, die der Dialog fuer das Original anboeten wuerde - der Katalogname steht damit vor dem Tausch fest.
    private func firstCandidate(_ f: Fixture) throws -> ExerciseTemplateSpec {
        let snapshot = try snapshot(of: f.session)
        return try XCTUnwrap(
            ExerciseReplacementAdvisor.candidates(
                replacing: snapshot.exercises[0].planSpec, siblings: [snapshot.exercises[1].planSpec], profile: .gymFull
            ).first
        )
    }

    /// Die Katalog-Vorlage mit diesem Namen - der Picker liest `template.id` von genau dieser Zeile (Bibliothek vorher saeen).
    private func catalogTemplate(named name: String, in f: Fixture) throws -> ExerciseTemplate {
        try XCTUnwrap(try f.context.fetch(FetchDescriptor<ExerciseTemplate>()).first { $0.name == name && !$0.isCustom })
    }

    /// Wie der Picker (`DayEditorView.addExercise(from:)`): eine Plan-Zeile mit der stabilen Vorlagen-ID der Katalog-Vorlage.
    private func pickerRow(for template: ExerciseTemplate, in f: Fixture) -> Exercise {
        let row = Exercise(name: template.name, exerciseTemplateID: template.id, sets: 3, orderIndex: 2, day: f.day)
        f.context.insert(row)
        return row
    }

    /// Eine abgeschlossene Session `daysFromNow` Tage von jetzt mit einem Arbeitssatz (`weight` x 5) an `exercise`.
    @discardableResult
    private func trainedSession(_ f: Fixture, on exercise: Exercise, weight: Double, daysFromNow: Double) -> WorkoutSession {
        let start = Date().addingTimeInterval(daysFromNow * 86_400)
        let session = WorkoutSession(startTime: start, endTime: start.addingTimeInterval(3_600), isCompleted: true, day: f.day)
        f.context.insert(session)
        f.context.insert(ExerciseLog(setIndex: 0, weight: weight, reps: 5, rir: 2, exercise: exercise, session: session))
        return session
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

        // Ohne den Pool-Helfer erreicht die Session den archivierten Ersatz nicht (der Alt-Fallback ueber Vorlage+Position
        // kann sogar auf die Original-Zeile fallen, wenn beide keine Vorlagen-ID tragen) - mit ihm loest er auch nach einer
        // Wiederaufnahme live auf, und zwar ueber die `instanceID`.
        let plain = SessionContentResolver.resolve(snapshot: snapshot, liveExercises: f.day.activeExercises)
        XCTAssertFalse(plain[0].exercise === replacement, "Kontrolle: ohne Pool nicht erreichbar")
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

        // Kuenftige Ersatzvorschlaege (Plan-Builder, naechster Dialog) rechnen mit demselben Planungsprofil: kein Kandidat
        // braucht das ausgeschlossene Geraet.
        let later = ExerciseReplacementAdvisor.candidates(
            replacing: try snapshot(of: f.session).exercises[1].planSpec, siblings: [], profile: planning.effectiveProfile
        )
        XCTAssertFalse(later.isEmpty, "Vorbedingung: Bankdruecken hat Alternativen ohne Langhantel")
        for candidate in later {
            if let requirement = candidate.equipmentRequirement,
               case .unmet = requirement.evaluate(against: planning.effectiveProfile) {
                XCTFail("\(candidate.name) braucht das ausgeschlossene Geraet")
            }
        }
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

    /// Der tatsaechlich trainierte Ersatz baut seine eigene Rekord-Historie unter SEINEM Namen auf: die Tausch-Einheit ist
    /// die Basis (der PR-Detektor braucht eine Vorgeschichte), die Folge-Einheit schlaegt sie - und kein Rekord landet
    /// unter dem Namen des Originals.
    func testTheReplacementBuildsItsOwnRecordHistoryUnderItsOwnName() throws {
        let f = try makeFixture()
        let replacement = try swapExercise(f, scope: .permanentInPlan, where: { !$0.isTimeBased && !$0.isCardio })
        f.context.insert(ExerciseLog(setIndex: 0, weight: 100, reps: 5, rir: 2, exercise: replacement, session: f.session))
        f.session.isCompleted = true
        let nextWeek = Date().addingTimeInterval(7 * 86_400)
        let later = WorkoutSession(
            startTime: nextWeek, endTime: nextWeek.addingTimeInterval(3_600), isCompleted: true, day: f.day
        )
        f.context.insert(later)
        f.context.insert(ExerciseLog(setIndex: 0, weight: 120, reps: 5, rir: 2, exercise: replacement, session: later))
        try f.context.save()

        let records = PersonalRecordSync.recordPRs(for: later, in: f.context)

        XCTAssertFalse(records.isEmpty, "120 kg schlagen die 100 kg der Tausch-Einheit")
        XCTAssertTrue(records.allSatisfy { $0.exerciseName == replacement.name })
        XCTAssertFalse(records.contains { $0.exerciseName == f.original.name })
    }

    // MARK: - Uebungsidentitaet (stabile Vorlagen-ID wie beim Picker)

    /// Derselbe Katalogeintrag hat dieselbe Identitaet, egal wie er in den Plan kam: der Ersatz traegt die ID der
    /// Katalog-Vorlage (wie eine Picker-Zeile) - an der Zeile, im Session-Snapshot und in den Logs. Frueher ueber den Picker
    /// trainiert, heute als Ersatz: EINE Rekord-Historie (sonst gruppiert der PRDetector ID und Name getrennt - kein Rekord).
    func testAReplacementSharesTheRecordHistoryOfThePickerRowOfTheSameCatalogExercise() throws {
        let f = try makeFixture()
        LibrarySeeder.seedIfNeeded(in: f.context)
        let replacement = try swapExercise(f, scope: .permanentInPlan, where: { !$0.isTimeBased && !$0.isCardio })
        let template = try catalogTemplate(named: replacement.name, in: f)
        XCTAssertEqual(replacement.exerciseTemplateID, template.id, "dieselbe stabile Identitaet wie eine Picker-Zeile")
        XCTAssertEqual(try snapshot(of: f.session).exercises[0].exerciseTemplateID, template.id)

        let picker = pickerRow(for: template, in: f)
        trainedSession(f, on: picker, weight: 100, daysFromNow: -7)
        let newLog = ExerciseLog(setIndex: 0, weight: 120, reps: 5, rir: 2, exercise: replacement, session: f.session)
        f.context.insert(newLog)
        f.session.isCompleted = true
        try f.context.save()
        XCTAssertEqual(newLog.exerciseTemplateIDSnapshot, template.id)

        let records = PersonalRecordSync.recordPRs(for: f.session, in: f.context)

        XCTAssertFalse(records.isEmpty, "120 kg schlagen die 100 kg der Picker-Zeile")
        XCTAssertTrue(records.allSatisfy { $0.exerciseTemplateID == template.id })
    }

    /// Umgekehrte Reihenfolge: erst als Ersatz trainiert, spaeter ueber den Picker - wieder dieselbe Rekord-Historie.
    func testAPickerRowTrainedAfterTheReplacementSharesItsRecordHistory() throws {
        let f = try makeFixture()
        LibrarySeeder.seedIfNeeded(in: f.context)
        let replacement = try swapExercise(f, scope: .permanentInPlan, where: { !$0.isTimeBased && !$0.isCardio })
        f.context.insert(ExerciseLog(setIndex: 0, weight: 100, reps: 5, rir: 2, exercise: replacement, session: f.session))
        f.session.isCompleted = true
        let template = try catalogTemplate(named: replacement.name, in: f)
        let picker = pickerRow(for: template, in: f)
        let later = trainedSession(f, on: picker, weight: 120, daysFromNow: 7)
        try f.context.save()

        let records = PersonalRecordSync.recordPRs(for: later, in: f.context)

        XCTAssertFalse(records.isEmpty, "120 kg ueber den Picker schlagen die 100 kg des Tauschs")
        XCTAssertTrue(records.allSatisfy { $0.exerciseTemplateID == template.id })
    }

    /// Nur eine EINDEUTIGE Katalog-Vorlage liefert die ID (Regel des `ExerciseTemplateIDBackfill`, auf den Katalog begrenzt):
    /// eine gleichnamige eigene Uebung wird nie verwechselt; fehlende oder mehrdeutige Katalog-Vorlagen lassen die Zeile
    /// namensbasiert - kein Raten, keine neue ID.
    func testOnlyAUniqueCatalogTemplateProvidesTheIdentity() throws {
        // Bibliothek nicht gesaet: keine Vorlage, keine ID.
        let bare = try makeFixture()
        XCTAssertNil(try swapExercise(bare, scope: .permanentInPlan).exerciseTemplateID)

        // Gleichnamige eigene Uebung: der Ersatz traegt die ID der KATALOG-Vorlage, nie die der eigenen.
        let withNamesake = try makeFixture()
        LibrarySeeder.seedIfNeeded(in: withNamesake.context)
        let target = try firstCandidate(withNamesake)
        let catalog = try catalogTemplate(named: target.name, in: withNamesake)
        let namesake = ExerciseTemplate(
            name: target.name, equipment: target.equipment, primaryMuscle: target.primaryMuscle, isCustom: true
        )
        withNamesake.context.insert(namesake)
        let replacement = try swapExercise(withNamesake, scope: .permanentInPlan, where: { $0.name == target.name })
        XCTAssertEqual(replacement.exerciseTemplateID, catalog.id)
        XCTAssertNotEqual(replacement.exerciseTemplateID, namesake.id)

        // Zwei Katalog-Vorlagen gleichen Namens: mehrdeutig, also keine ID.
        let ambiguous = try makeFixture()
        LibrarySeeder.seedIfNeeded(in: ambiguous.context)
        let ambiguousTarget = try firstCandidate(ambiguous)
        ambiguous.context.insert(ExerciseTemplate(
            name: ambiguousTarget.name, equipment: ambiguousTarget.equipment, primaryMuscle: ambiguousTarget.primaryMuscle
        ))
        let unresolved = try swapExercise(ambiguous, scope: .permanentInPlan, where: { $0.name == ambiguousTarget.name })
        XCTAssertNil(unresolved.exerciseTemplateID)
    }

    /// Bestehende namensbasierte Historie derselben Katalog-Uebung (Zeile ohne Vorlagen-ID, z. B. aus einem generierten
    /// Plan) bleibt exakt wie sie ist: nichts wird geloescht, umgeschrieben oder still mit der ID-Gruppe zusammengefuehrt.
    /// Das Zusammenfuehren beider Gruppen ist eine eigene, kontrollierte Migration (Folge-Issue) - kein Namens-Raten im
    /// PRDetector.
    func testExistingNameBasedHistoryStaysUntouchedAndIsNotMergedIntoTheIdentityGroup() throws {
        let f = try makeFixture()
        LibrarySeeder.seedIfNeeded(in: f.context)
        let replacement = try swapExercise(f, scope: .permanentInPlan, where: { !$0.isTimeBased && !$0.isCardio })
        let legacy = Exercise(name: replacement.name, sets: 3, orderIndex: 2, day: f.day)
        f.context.insert(legacy)
        trainedSession(f, on: legacy, weight: 100, daysFromNow: -7)
        let legacyLog = try XCTUnwrap(legacy.logs.first)
        f.context.insert(ExerciseLog(setIndex: 0, weight: 120, reps: 5, rir: 2, exercise: replacement, session: f.session))
        f.session.isCompleted = true
        try f.context.save()
        let recordRowsBefore = try f.context.fetchCount(FetchDescriptor<PersonalRecordEntry>())

        let records = PersonalRecordSync.recordPRs(for: f.session, in: f.context)

        XCTAssertNil(legacy.exerciseTemplateID)
        XCTAssertNil(legacyLog.exerciseTemplateIDSnapshot, "die Alt-Historie wird nicht umgeschrieben")
        XCTAssertEqual(legacy.logs.count, 1)
        XCTAssertEqual(legacyLog.weight, 100)
        XCTAssertTrue(records.isEmpty, "keine stille Zusammenfuehrung der Namens- mit der ID-Gruppe")
        XCTAssertEqual(try f.context.fetchCount(FetchDescriptor<PersonalRecordEntry>()), recordRowsBefore)
    }

    // MARK: - Mehrfacher Austausch

    /// Mehrere Tausche am selben Platz (dauerhaft, nur Session, dauerhaft ...): zu jedem Zeitpunkt genau EINE aktive Zeile am
    /// Platz, keine Zeile wird geloescht, die Session loest immer auf die letzte auf.
    func testSeveralSwapsAtOneSlotKeepExactlyOneActiveRowAndDeleteNothing() throws {
        let f = try makeFixture()
        let first = try swapExercise(f, scope: .permanentInPlan)
        let second = try swapExercise(f, scope: .permanentInPlan, live: first)
        let third = try swapExercise(f, scope: .thisSessionOnly, live: second)
        let fourth = try swapExercise(f, scope: .permanentInPlan, live: third)

        let slot = f.day.activeExercises.filter { $0.orderIndex == 0 }
        XCTAssertEqual(slot.count, 1, "genau eine aktive Zeile am Platz, keine Dublette")
        XCTAssertTrue(slot.first === fourth)
        XCTAssertEqual(f.day.activeExercises.count, 2)
        XCTAssertEqual(f.day.exercises.count, 6, "nichts geloescht: Original, vier Ersatz-Zeilen und der Nachbar")
        for archived in [f.original, first, second, third] {
            XCTAssertTrue(archived.isArchived)
        }
        let rows = try resolved(f)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[0].exercise === fourth)
        XCTAssertTrue(rows[1].exercise === f.sibling)
    }

    /// Tausche an zwei verschiedenen Plaetzen derselben Session sind unabhaengig voneinander.
    func testSwapsAtTwoDifferentSlotsAreIndependent() throws {
        let f = try makeFixture()
        let atFirstSlot = try swapExercise(f, scope: .permanentInPlan)
        let atSecondSlot = try swapExercise(f, scope: .thisSessionOnly, position: 1)

        let rows = try resolved(f)
        XCTAssertTrue(rows[0].exercise === atFirstSlot)
        XCTAssertTrue(rows[1].exercise === atSecondSlot)
        XCTAssertTrue(f.original.isArchived)
        XCTAssertFalse(f.sibling.isArchived, "Option 1 laesst den Plan am zweiten Platz unveraendert")
        XCTAssertTrue(atSecondSlot.isArchived)
        XCTAssertEqual(f.day.activeExercises.count, 2)
    }

    /// Dasselbe (veraltete) Dialog-Ergebnis zweimal bestaetigt - etwa durch einen zweiten Tipp, waehrend das Sheet noch
    /// ausblendet: der zweite Aufruf aendert nichts, es bleibt bei EINER aktiven Zeile am Platz.
    func testAStaleSecondRequestForAnAlreadySwappedEntryChangesNothing() throws {
        let f = try makeFixture()
        let before = try snapshot(of: f.session)
        let staleEntry = before.exercises[0]
        let alternative = try XCTUnwrap(
            ExerciseReplacementAdvisor.candidates(
                replacing: staleEntry.planSpec, siblings: [before.exercises[1].planSpec], profile: .gymFull
            ).first
        )
        let first = try XCTUnwrap(
            SessionExerciseReplacer.replace(
                staleEntry, liveExercise: f.original, with: alternative, scope: .permanentInPlan, in: f.session,
                profile: f.profile, context: f.context
            )
        )
        let jsonAfterFirst = f.session.contentSnapshotJSON

        let second = SessionExerciseReplacer.replace(
            staleEntry, liveExercise: f.original, with: alternative, scope: .permanentInPlan, in: f.session,
            profile: f.profile, context: f.context
        )

        XCTAssertNil(second)
        XCTAssertEqual(f.day.exercises.count, 3, "keine zweite Ersatz-Zeile")
        XCTAssertEqual(f.day.activeExercises.count, 2, "genau eine aktive Zeile am Platz")
        XCTAssertTrue(f.day.activeExercises.contains { $0 === first })
        XCTAssertEqual(f.session.contentSnapshotJSON, jsonAfterFirst)
    }

    // MARK: - Wiederaufnahme nach App-Neustart

    /// Ein frischer Context auf demselben Store sieht nur, was gespeichert ist - wie ein Kaltstart. Die Session loest ihren
    /// Snapshot dort auf die Ersatz-Zeile auf (Option 1: archiviert, Option 2: aktiv); das Original bleibt wie es war.
    func testResumingAfterARestartResolvesTheReplacementFromAFreshContext() throws {
        let cases: [(scope: ExerciseReplacementScope, replacementArchived: Bool, originalArchived: Bool)] = [
            (.thisSessionOnly, true, false),
            (.permanentInPlan, false, true),
        ]
        for testCase in cases {
            let f = try makeFixture()
            let replacement = try swapExercise(f, scope: testCase.scope)
            let replacementID = try XCTUnwrap(replacement.instanceID)
            let originalID = try XCTUnwrap(f.original.instanceID)

            let fresh = ModelContext(f.container)
            let session = try XCTUnwrap(try fresh.fetch(FetchDescriptor<WorkoutSession>()).first)
            let day = try XCTUnwrap(session.day)
            guard case .available(let snapshot) = session.contentSnapshotState else {
                return XCTFail("der Snapshot muss nach dem Neustart lesbar sein: \(testCase.scope)")
            }
            let rows = SessionContentResolver.resolve(
                snapshot: snapshot, liveExercises: SessionContentResolver.liveExercises(for: day, snapshot: snapshot)
            )

            XCTAssertEqual(rows.count, 2, "\(testCase.scope)")
            XCTAssertEqual(rows[0].exercise?.instanceID, replacementID, "die Session trainiert den Ersatz: \(testCase.scope)")
            XCTAssertEqual(rows[1].exercise?.name, "Bankdrücken", "\(testCase.scope)")
            XCTAssertEqual(day.exercises.first { $0.instanceID == replacementID }?.isArchived, testCase.replacementArchived)
            XCTAssertEqual(day.exercises.first { $0.instanceID == originalID }?.isArchived, testCase.originalArchived)
        }
    }

    // MARK: - Ersatz mitten im Training geloescht

    /// Eine liegengebliebene, nie genutzte Ersatz-Zeile einer frueheren Einheit gleicht der geloeschten in Platz, Vorlage
    /// und Name. Sie darf den Eintrag nicht uebernehmen, sonst landen Saetze auf einer unsichtbaren Zeile.
    func testADeletedReplacementStaysReadOnlyDespiteAnUnusedLookAlike() throws {
        let f = try makeFixture()
        let replacement = try swapExercise(f, scope: .permanentInPlan)
        let leftover = Exercise(
            name: replacement.name, exerciseTemplateID: replacement.exerciseTemplateID, orderIndex: 0,
            isArchived: true, swappedFromOriginal: f.original, day: f.day
        )
        f.context.insert(leftover)
        // Wie `DayEditorView.commitExerciseDeletion`: loeschen und neu nummerieren.
        f.context.delete(replacement)
        f.sibling.orderIndex = 0
        try f.context.save()

        let rows = try resolved(f)

        guard rows.count == 2 else { return XCTFail("beide Eintraege bleiben sichtbar: \(rows)") }
        XCTAssertNil(rows[0].exercise)
        XCTAssertTrue(rows[1].exercise === f.sibling)
    }

    // MARK: - Progression

    /// Die Progression laeuft auf der Zeile, die tatsaechlich trainiert wurde: nach einem dauerhaften Tausch steigt das
    /// Gewicht des Ersatzes (eigene Logs), das des Originals bleibt. Beim Tausch nur fuer diese Einheit ist der Ersatz im
    /// Plan unsichtbar und wird nicht fortgeschrieben - das Original wird weder gesteigert noch gesenkt.
    func testProgressionRunsOnTheReplacementAndNeverTouchesTheOriginal() throws {
        for scope in [ExerciseReplacementScope.permanentInPlan, .thisSessionOnly] {
            let f = try makeFixture()
            f.original.suggestedWeight = 100
            let replacement = try swapExercise(f, scope: scope, where: { !$0.isTimeBased && !$0.isCardio })
            for setIndex in 0..<replacement.sets {
                f.context.insert(ExerciseLog(
                    setIndex: setIndex, weight: 60, reps: replacement.repsMax, rir: 5,
                    exercise: replacement, session: f.session
                ))
            }
            f.session.isCompleted = true
            try f.context.save()

            let outcomes = ProgressionApplicator.apply(to: f.session, in: f.context, defaults: makeDefaults())

            XCTAssertEqual(f.original.suggestedWeight, 100, "das Gewicht des Originals bleibt unberuehrt: \(scope)")
            if scope.changesPlan {
                XCTAssertEqual(outcomes.map(\.exerciseName), [replacement.name])
                XCTAssertEqual(
                    replacement.suggestedWeight, 60 + replacement.progressionStep, "der Ersatz steigt aus seinen eigenen Logs"
                )
            } else {
                XCTAssertTrue(outcomes.isEmpty, "der unsichtbare Session-Ersatz schreibt nichts fort, das Original nichts um")
            }
        }
    }

    // MARK: - Abbruch

    /// Wird die Session nach einem Tausch "nur diese Einheit" verworfen, bleibt der Plan exakt wie er war: Original und
    /// Nachbar aktiv.
    func testDiscardingTheSessionAfterASessionOnlySwapLeavesThePlanAsItWas() throws {
        let f = try makeFixture()
        _ = try swapExercise(f, scope: .thisSessionOnly)

        f.context.delete(f.session)
        try f.context.save()

        XCTAssertFalse(f.original.isArchived)
        XCTAssertEqual(f.day.activeExercises.map(\.name).sorted(), ["Bankdrücken", "Kniebeuge"])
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
