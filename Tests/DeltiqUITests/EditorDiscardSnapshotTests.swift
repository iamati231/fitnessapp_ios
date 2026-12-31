#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import XCTest
import SwiftData
import DeltiqCore
import DeltiqData
@testable import DeltiqUI

/// UI-Refactor (Korrektur, Punkt 5; erweitert um die 3. Korrektur-Runde
/// V1-V3): gezielte Tests fuer die Capture/Apply/Equatable-Vertraege der
/// vier Editor-Snapshot-Structs (`ExerciseSnapshot`, `TrainingDaySnapshot`,
/// `PlanMetaSnapshot`, `ProfileMetaSnapshot`) UND fuer die `internal`
/// Pure-Logic-Funktionen, die `PlanEditorView`/`DayEditorView` fuer
/// Reorder-Discard (V1) und Plan-Reaktivierung (V3) tragen. Diese Structs/
/// Funktionen sind `internal` (nicht `public`), deshalb `@testable import
/// DeltiqUI`.
///
/// Diese Datei ist wie ihre Produktionsdateien `#if canImport(SwiftUI) &&
/// canImport(SwiftData)`-gegated und existiert auf Linux schlicht nicht
/// (die Bedingung ist dort `false`) — sie kompiliert und laeuft NUR auf
/// einem Apple-Runner (z.B. dem macOS-CI-Runner, der dieses Package schon
/// heute baut, siehe Kommentare in DayEditorView.swift/PlanEditorView.swift
/// zu `Mindestversion macOS 14`). Linux-`swift test` ist fuer diese Datei
/// keine Verifikation — das gilt fuer alle SwiftUI-gegateten Dateien dieses
/// Pakets, nicht nur fuer diese.
///
/// V1/V3-Tests instanziieren `PlanEditorView`/`DayEditorView` direkt als
/// reinen Struct-Wert (ueber ihren oeffentlichen `init(plan:)`/`init(day:)`)
/// und rufen NUR `internal` Funktionen auf, die ausschliesslich den
/// uebergebenen `plan`/`day` (ein `@Bindable`-Parameter — ein normaler
/// Objekt-Verweis, kein SwiftUI-Rendering noetig) sowie ihre eigenen,
/// EXPLIZITEN Parameter anfassen (`comparedTo:`/`usingSnapshot:`/
/// `otherActivePlanIDsAtOpen:amongCandidates:`) — nie `@Query`- oder
/// `@Environment`-rueckgebundene Properties (`allPlans`, `modelContext`,
/// `dismiss`, `navigation`). Deshalb ist das Konstruieren der View hier
/// sicher, obwohl kein echter SwiftUI-/`.modelContainer`-Rendering-Kontext
/// existiert.
///
/// WICHTIGE EINSCHRAENKUNG (per echtem Apple-CI-Lauf bestaetigt, Korrektur
/// post-Review/Finding 3): das gilt NICHT fuer eine `@State`-MUTATION, die
/// in einem Methodenaufruf gesetzt und erst in einem SPAETEREN Aufruf auf
/// derselben direkt konstruierten View-Instanz wieder gelesen wird (z.B.
/// `view.rebaselineTargetEnvironment()` gefolgt von `view.revertToSnapshot()`).
/// Ohne lebenden SwiftUI-Graph ist `@State`s `_location` `nil` — `State`s
/// `nonmutating set` hat dann keine dauerhafte Stelle zum Schreiben, die
/// Mutation geht beim naechsten Methodenaufruf verloren (im echten, lebenden
/// View-Baum ist `_location` laengst verbunden und die Sequenz funktioniert
/// korrekt — reiner Pruef-Artefakt dieses Patterns, kein Produktionsbug).
/// Betroffene Tests bilden die Funktionskoerper deshalb auf einem lokalen
/// `var snapshot` nach (siehe `testPlanMetaSnapshotTargetedRebaselineLeaves-
/// OtherFieldsDirty`) statt die View-Methoden direkt zu verketten.
/// Ein reiner LESE-Zugriff auf eine bei `init` gesetzte `@State`-Property
/// (z.B. `dayWeekdayAtOpen` in V1) ist davon nicht betroffen — der
/// Init-Wert steht unabhaengig von `_location` sicher zur Verfuegung.
///
/// Was hier NACH WIE VOR NICHT getestet wird (braucht einen echten View-/
/// UI-Test-Harness, den dieses Repo nicht hat): die eigentliche View-
/// Verdrahtung (DeltiqHeader-Chevron/Checkmark, Discard-Dialog, `.onChange`-
/// Unterdrueckung waehrend eines Reverts, `.interactiveDismissDisabled`/
/// `.deltiqSwipeBackEnabled`, `.onAppear`s Erfassung von
/// `otherActivePlanIDsAtOpen` aus der LIVE `allPlans`-Query) sowie
/// Cross-Entity-Seiteneffekte, die nicht in einer der hier getesteten reinen
/// Funktionen liegen (Custom-Template-Ruecksync in `ExerciseEditorView.
/// revertToSnapshot()`). Diese bleiben nur per echtem Geraete-/Simulator-
/// Test verifizierbar.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class EditorDiscardSnapshotTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    // MARK: - ExerciseSnapshot

    func testExerciseSnapshotCaptureThenApplyIsNoOp() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let exercise = Exercise(name: "Bench Press", sets: 4, repsMin: 6, repsMax: 10, notes: "locker")
        ctx.insert(exercise)

        let snapshot = ExerciseSnapshot.capture(from: exercise)
        snapshot.apply(to: exercise)

        XCTAssertEqual(exercise.sets, 4)
        XCTAssertEqual(exercise.repsMin, 6)
        XCTAssertEqual(exercise.repsMax, 10)
        XCTAssertEqual(exercise.notes, "locker")
    }

    func testExerciseSnapshotDetectsFieldChange() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let exercise = Exercise(name: "Back Squat", sets: 3)
        ctx.insert(exercise)

        let snapshot = ExerciseSnapshot.capture(from: exercise)
        exercise.sets = 5
        XCTAssertNotEqual(snapshot, ExerciseSnapshot.capture(from: exercise))
    }

    /// Kernvertrag von `revertToSnapshot()`: mehrere Felder gleichzeitig
    /// geaendert (inkl. Custom-Metadaten), ein einziges `apply(to:)` muss
    /// ALLE wieder auf den Ausgangszustand bringen — kein Teil-Rollback.
    func testExerciseSnapshotApplyRevertsMultipleFieldsAtOnce() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let exercise = Exercise(
            name: "Eigene Übung", sets: 3, repsMin: 8, repsMax: 12,
            isCardio: false, isCompound: false,
            primaryMuscle: .chest, equipment: .bodyweight
        )
        ctx.insert(exercise)
        let snapshot = ExerciseSnapshot.capture(from: exercise)

        exercise.sets = 10
        exercise.isCardio = true
        exercise.isCompound = true
        exercise.primaryMuscle = .back
        exercise.equipment = .barbell
        exercise.notes = "geändert"
        XCTAssertNotEqual(snapshot, ExerciseSnapshot.capture(from: exercise))

        snapshot.apply(to: exercise)
        XCTAssertEqual(exercise.sets, 3)
        XCTAssertFalse(exercise.isCardio)
        XCTAssertFalse(exercise.isCompound)
        XCTAssertEqual(exercise.primaryMuscle, .chest)
        XCTAssertEqual(exercise.equipment, .bodyweight)
        XCTAssertNil(exercise.notes)
        XCTAssertEqual(snapshot, ExerciseSnapshot.capture(from: exercise))
    }

    // MARK: - TrainingDaySnapshot

    func testTrainingDaySnapshotCaptureThenApplyIsNoOp() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let day = TrainingDay(name: "Push Day", weekday: 2, type: .custom, nextIntensity: .heavy)
        ctx.insert(day)

        let snapshot = TrainingDaySnapshot.capture(from: day)
        snapshot.apply(to: day)

        XCTAssertEqual(day.weekday, 2)
        XCTAssertEqual(day.type, .custom)
        XCTAssertEqual(day.nextIntensity, .heavy)
    }

    /// `metaSection`-Scope (siehe Doc-Kommentar am Struct): Typ-Wechsel auf
    /// `.rest` und zurueck ist das zentrale Szenario fuer die
    /// Ruhetag-Darstellung — muss vollstaendig revertierbar sein.
    func testTrainingDaySnapshotRevertsTypeAndTimeFormatChange() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let day = TrainingDay(name: "Montag", weekday: 2, type: .custom)
        ctx.insert(day)
        let snapshot = TrainingDaySnapshot.capture(from: day)

        day.type = .rest
        day.timeFormat = .amrap
        day.timeCapMinutes = 20
        XCTAssertNotEqual(snapshot, TrainingDaySnapshot.capture(from: day))

        snapshot.apply(to: day)
        XCTAssertEqual(day.type, .custom)
        XCTAssertNil(day.timeFormat)
        XCTAssertNil(day.timeCapMinutes)
    }

    // MARK: - PlanMetaSnapshot

    func testPlanMetaSnapshotCaptureThenApplyIsNoOp() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Mein Plan", weeks: 8, isActive: true, targetEnvironment: .gym)
        ctx.insert(plan)

        let snapshot = PlanMetaSnapshot.capture(from: plan)
        snapshot.apply(to: plan)

        XCTAssertEqual(plan.weeks, 8)
        XCTAssertTrue(plan.isActive)
        XCTAssertEqual(plan.targetEnvironment, .gym)
    }

    /// Kernvertrag der Korrektur: `targetEnvironment` UND `isActive` sind
    /// jetzt Teil des Snapshots (vorher bewusst ausgeschlossen) — ein
    /// einziges `apply(to:)` muss beide zusammen mit den einfachen Feldern
    /// zuruecksetzen.
    func testPlanMetaSnapshotRevertsEnvironmentAndActiveFlagTogether() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Plan A", weeks: 12, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)
        let snapshot = PlanMetaSnapshot.capture(from: plan)

        plan.weeks = 4
        plan.isActive = true
        plan.targetEnvironment = .homeGym
        XCTAssertNotEqual(snapshot, PlanMetaSnapshot.capture(from: plan))

        snapshot.apply(to: plan)
        XCTAssertEqual(plan.weeks, 12)
        XCTAssertFalse(plan.isActive)
        XCTAssertEqual(plan.targetEnvironment, .gym)
        XCTAssertEqual(snapshot, PlanMetaSnapshot.capture(from: plan))
    }

    // MARK: - ProfileMetaSnapshot

    func testProfileMetaSnapshotCaptureThenApplyIsNoOp() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 0), heightCm: 180, profile: .male,
            trainingGoal: .hybrid
        )
        ctx.insert(profile)

        let snapshot = ProfileMetaSnapshot.capture(from: profile)
        snapshot.apply(to: profile)

        XCTAssertEqual(profile.heightCm, 180)
        XCTAssertEqual(profile.profile, .male)
        XCTAssertEqual(profile.trainingGoal, .hybrid)
    }

    /// Review ES-07: "Aus Health uebernehmen" aendert auch die Groesse.
    func testProfileMetaSnapshotRevertsTheHeight() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let profile = UserBodyProfile(birthDate: Date(timeIntervalSince1970: 0), heightCm: 180, profile: .male)
        ctx.insert(profile)
        let snapshot = ProfileMetaSnapshot.capture(from: profile)

        profile.heightCm = 186
        XCTAssertNotEqual(snapshot, ProfileMetaSnapshot.capture(from: profile), "Verwerfen wird angeboten")
        snapshot.apply(to: profile)

        XCTAssertEqual(profile.heightCm, 180)
    }

    // MARK: - Korrektur-Runde 3 (V1/V2/V3)

    /// Korrektur V2: `rebaselineTargetEnvironment()` (PlanEditorView) macht
    /// NUR `targetEnvironment` zur neuen Baseline — ein zu diesem Zeitpunkt
    /// noch offener, unabhaengiger Formular-Edit (`customName`) muss
    /// weiterhin dirty UND per Discard revertierbar bleiben. Ein frueheres
    /// volles `PlanMetaSnapshot.capture(from:)` (das jetzt behobene V2-
    /// Problem) haette beide Aenderungen faelschlich gemeinsam bestaetigt.
    func testPlanMetaSnapshotTargetedRebaselineLeavesOtherFieldsDirty() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Plan A", weeks: 12, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)
        var snapshot = PlanMetaSnapshot.capture(from: plan)

        // Zwei unabhaengige, gleichzeitig offene Aenderungen:
        plan.customName = "Mein Plan"        // noch unbestaetigter Formular-Edit
        plan.targetEnvironment = .homeGym    // wird GLEICH ueber Adapt/Restore bestaetigt
        XCTAssertNotEqual(snapshot, PlanMetaSnapshot.capture(from: plan))

        // Entspricht exakt PlanEditorView.rebaselineTargetEnvironment().
        snapshot.targetEnvironment = plan.targetEnvironment

        XCTAssertEqual(snapshot.targetEnvironment, plan.targetEnvironment, "targetEnvironment gilt jetzt als bestaetigt")
        XCTAssertNotEqual(snapshot, PlanMetaSnapshot.capture(from: plan), "customName bleibt ein offener, dirty Edit")
        XCTAssertNotEqual(snapshot.customName, plan.customName)

        snapshot.apply(to: plan)
        XCTAssertNil(plan.customName, "customName muss beim Verwerfen zurueckgerollt werden")
        XCTAssertEqual(plan.targetEnvironment, .homeGym, "targetEnvironment bleibt bestaetigt, kein Rollback")
    }

    /// Geraete-Nachtest (Runde 6, docs/DELTIQ_DEVICE_ACCEPTANCE.md, D06):
    /// "Cancel" in den drei Umgebungswechsel-Dialogen schrieb bisher direkt
    /// `plan.targetEnvironment = swap.oldEnv`, was denselben `.onChange`-
    /// Handler erneut feuerte und reproduzierbar in einen Adapt<->Restore-
    /// Dialog-Ping-Pong lief, aus dem Cancel nicht herausfuehrte (zweimal
    /// unabhaengig auf dem Geraet reproduziert). Fix: nur eine Wahl im Picker
    /// startet den Ablauf (`pickedEnvironment`). Dieser Test deckt nur die reine
    /// Rueckschreibung ab — das eigentliche Cascade-Verhalten haengt an SwiftUIs
    /// `.onChange` und ist nur per Geraete-/UI-Test pruefbar (siehe Dokument, Runde 6).
    func testRevertTargetEnvironmentRestoresPriorValue() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Plan", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)

        let view = PlanEditorView(plan: plan)
        plan.targetEnvironment = .noEquipment
        view.revertTargetEnvironment(to: .gym)
        XCTAssertEqual(plan.targetEnvironment, .gym)
    }

    /// TestFlight-Crash (0.1.0/38, 2026-11-15): Navigation+Delete-Race.
    /// `WorkoutRootView`s `navigationDestination(for: TrainingPlan.self)`
    /// kann `PlanEditorView(plan:)` mit einem bereits geloeschten+gesaveten
    /// Plan aufrufen. Vor dem Fix crashte `init` reproduzierbar beim ersten
    /// Lesezugriff auf eine Schema-Property (`PlanMetaSnapshot.capture` liest
    /// `plan.targetEnvironment`) mit einem SwiftData-Fatal-Error. Regression:
    /// `init` darf auf einem geloeschten Plan weder crashen noch
    /// `isPlanStillValid` faelschlich `true` liefern.
    func testPlanEditorViewOnDeletedPlanDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Weg", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)
        try ctx.save()
        ctx.delete(plan)
        try ctx.save()

        let view = PlanEditorView(plan: plan)
        XCTAssertFalse(view.isPlanStillValid, "Ein geloeschter+gesaveter Plan muss als ungueltig erkannt werden")
    }

    /// Gegenprobe: ein normaler, eingefuegter Plan bleibt gueltig.
    func testPlanEditorViewOnLivePlanIsValid() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Da", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)

        let view = PlanEditorView(plan: plan)
        XCTAssertTrue(view.isPlanStillValid)
    }

    /// PR #54 Review: deckt die Race ab, die ein einmalig in `init` gecachtes
    /// `let` NICHT abgedeckt haette - `plan` wird ERST NACH der Konstruktion
    /// dieser View geloescht (z.B. waehrend die View schon auf dem
    /// Navigation-Stack liegt), ein spaeterer `body`-Durchlauf derselben
    /// View-Instanz muss das trotzdem erkennen. `isPlanStillValid` ist dafuer
    /// jetzt eine computed Property (siehe dortige Doku) - dieselbe
    /// View-Instanz liest nach dem Delete+Save erneut `false`, ohne neu
    /// konstruiert zu werden.
    func testPlanEditorViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Weg", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)

        let view = PlanEditorView(plan: plan)
        XCTAssertTrue(view.isPlanStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(plan)
        try ctx.save()

        XCTAssertFalse(view.isPlanStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

    /// Korrektur V1 (PlanEditorView): reines Umsortieren der Tage (Wochentage
    /// rotiert, siehe `moveDays`) OHNE jede andere Aenderung muss als dirty
    /// erkannt und exakt zurueckgerollt werden.
    func testPlanEditorViewDetectsAndRevertsDayReorder() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Plan", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)
        let monday = TrainingDay(name: "A", weekday: 2, type: .custom, plan: plan)
        let wednesday = TrainingDay(name: "B", weekday: 4, type: .custom, plan: plan)
        ctx.insert(monday)
        ctx.insert(wednesday)

        let view = PlanEditorView(plan: plan)
        let weekdayAtOpen: [PersistentIdentifier: Int] = [
            monday.persistentModelID: monday.weekday,
            wednesday.persistentModelID: wednesday.weekday
        ]
        XCTAssertFalse(view.dayOrderIsDirty(comparedTo: weekdayAtOpen))

        // Simuliert einen Drag&Drop-Reorder (siehe `moveDays`): die beiden
        // Wochentag-Werte tauschen den Platz.
        monday.weekday = 4
        wednesday.weekday = 2
        XCTAssertTrue(view.dayOrderIsDirty(comparedTo: weekdayAtOpen))

        view.revertDayOrder(usingSnapshot: weekdayAtOpen)
        XCTAssertEqual(monday.weekday, 2)
        XCTAssertEqual(wednesday.weekday, 4)
        XCTAssertFalse(view.dayOrderIsDirty(comparedTo: weekdayAtOpen))
    }

    /// Korrektur V1: ein NEU angelegter Tag (kein Eintrag im Open-Snapshot)
    /// bleibt beim Reorder-Revert unangetastet — Anlegen ist eine eigene,
    /// sofort wirksame Aktion (siehe `dayWeekdayAtOpen`-Doc).
    func testPlanEditorViewIgnoresNewlyAddedDayInReorderRevert() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Plan", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)
        let monday = TrainingDay(name: "A", weekday: 2, type: .custom, plan: plan)
        ctx.insert(monday)

        let view = PlanEditorView(plan: plan)
        let weekdayAtOpen: [PersistentIdentifier: Int] = [monday.persistentModelID: monday.weekday]

        let newDay = TrainingDay(name: "C", weekday: 7, type: .custom, plan: plan)
        ctx.insert(newDay)
        XCTAssertFalse(view.dayOrderIsDirty(comparedTo: weekdayAtOpen), "Ein neuer Tag allein ist kein Reorder")

        view.revertDayOrder(usingSnapshot: weekdayAtOpen)
        XCTAssertEqual(newDay.weekday, 7, "Neu angelegte Tage bleiben beim Reorder-Revert unangetastet")
    }

    /// Korrektur V1 (DayEditorView): reines Umsortieren der Uebungen
    /// (`orderIndex`, siehe `moveExercises`) OHNE jede andere Aenderung muss
    /// als dirty erkannt und exakt zurueckgerollt werden.
    func testDayEditorViewDetectsAndRevertsExerciseReorder() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let day = TrainingDay(name: "Tag", weekday: 2, type: .custom)
        ctx.insert(day)
        let first = Exercise(name: "Bench Press", orderIndex: 0, day: day)
        let second = Exercise(name: "Back Squat", orderIndex: 1, day: day)
        ctx.insert(first)
        ctx.insert(second)

        let view = DayEditorView(day: day)
        let orderAtOpen: [PersistentIdentifier: Int] = [
            first.persistentModelID: first.orderIndex,
            second.persistentModelID: second.orderIndex
        ]
        XCTAssertFalse(view.exerciseOrderIsDirty(comparedTo: orderAtOpen))

        first.orderIndex = 1
        second.orderIndex = 0
        XCTAssertTrue(view.exerciseOrderIsDirty(comparedTo: orderAtOpen))

        view.revertExerciseOrder(usingSnapshot: orderAtOpen)
        XCTAssertEqual(first.orderIndex, 0)
        XCTAssertEqual(second.orderIndex, 1)
        XCTAssertFalse(view.exerciseOrderIsDirty(comparedTo: orderAtOpen))
    }

    /// Korrektur V1: eine NEU hinzugefuegte Uebung (kein Eintrag im
    /// Open-Snapshot) bleibt beim Reorder-Revert unangetastet — Hinzufuegen
    /// ist eine eigene, sofort wirksame Aktion (siehe
    /// `exerciseOrderIndexAtOpen`-Doc).
    func testDayEditorViewIgnoresNewlyAddedExerciseInReorderRevert() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let day = TrainingDay(name: "Tag", weekday: 2, type: .custom)
        ctx.insert(day)
        let first = Exercise(name: "Bench Press", orderIndex: 0, day: day)
        ctx.insert(first)

        let view = DayEditorView(day: day)
        let orderAtOpen: [PersistentIdentifier: Int] = [first.persistentModelID: first.orderIndex]

        let added = Exercise(name: "Back Squat", orderIndex: 1, day: day)
        ctx.insert(added)
        XCTAssertFalse(view.exerciseOrderIsDirty(comparedTo: orderAtOpen), "Eine neue Uebung allein ist kein Reorder")

        view.revertExerciseOrder(usingSnapshot: orderAtOpen)
        XCTAssertEqual(added.orderIndex, 1, "Neu hinzugefuegte Uebungen bleiben beim Reorder-Revert unangetastet")
    }

    /// Audit-Fund (identische Crash-Klasse wie der bereits gefixte
    /// PlanEditorView, siehe `testPlanEditorViewOnDeletedPlanDoesNotCrash`):
    /// `WorkoutRootView`s `navigationDestination(for: TrainingDay.self)` kann
    /// `DayEditorView(day:)` mit einem bereits geloeschten+gesaveten Tag
    /// aufrufen. Vor dem Fix crashte `init` reproduzierbar beim ersten
    /// Lesezugriff auf eine Schema-Property (`TrainingDaySnapshot.capture`
    /// liest `day.customName` etc., `day.activeExercises`) mit einem
    /// SwiftData-Fatal-Error.
    func testDayEditorViewOnDeletedDayDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let day = TrainingDay(name: "Weg", weekday: 2, type: .custom)
        ctx.insert(day)
        try ctx.save()
        ctx.delete(day)
        try ctx.save()

        let view = DayEditorView(day: day)
        XCTAssertFalse(view.isDayStillValid, "Ein geloeschter+gesaveter Tag muss als ungueltig erkannt werden")
    }

    /// Gegenprobe: ein normaler, eingefuegter Tag bleibt gueltig.
    func testDayEditorViewOnLiveDayIsValid() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let day = TrainingDay(name: "Da", weekday: 2, type: .custom)
        ctx.insert(day)

        let view = DayEditorView(day: day)
        XCTAssertTrue(view.isDayStillValid)
    }

    /// PR #56 Review: deckt dieselbe Race wie
    /// `testPlanEditorViewDetectsDeletionAfterConstruction` ab, nur fuer
    /// `DayEditorView` — `day` wird ERST NACH der Konstruktion geloescht,
    /// ein spaeterer `body`-Durchlauf derselben View-Instanz muss das
    /// trotzdem erkennen (`isDayStillValid` ist dafuer jetzt eine computed
    /// Property, siehe dortige Doku).
    func testDayEditorViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let day = TrainingDay(name: "Weg", weekday: 2, type: .custom)
        ctx.insert(day)

        let view = DayEditorView(day: day)
        XCTAssertTrue(view.isDayStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(day)
        try ctx.save()

        XCTAssertFalse(view.isDayStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

    /// Korrektur V3 — das eigentliche gemeldete Szenario: Plan A ist aktiv,
    /// User oeffnet den Editor fuer Plan B, schaltet B an (verdraengt A ueber
    /// `setActive(true)`) und wieder aus (`setActive(false)` reaktiviert
    /// NIEMANDEN automatisch). A bleibt danach faelschlich inaktiv, obwohl
    /// B wieder exakt im Ausgangszustand ist — `plansToReactivateOnDiscard`
    /// muss A trotzdem anhand der beim Oeffnen erfassten ID wiederfinden.
    func testPlanToReactivateOnDiscardSurvivesOnOffToggleSequence() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let planA = TrainingPlan(name: "A", weeks: 8, isActive: true, targetEnvironment: .gym)
        let planB = TrainingPlan(name: "B", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(planA)
        ctx.insert(planB)

        let view = PlanEditorView(plan: planB)
        let otherAtOpen = planA.persistentModelID // von .onAppear erfasst, als B's Editor oeffnete

        // "B einschalten" (wie setActive(true), verdraengt A):
        planA.isActive = false
        planB.isActive = true
        // "B wieder ausschalten" (wie setActive(false), reaktiviert niemanden):
        planB.isActive = false

        XCTAssertFalse(planA.isActive, "A ist nach der Toggle-Sequenz faelschlich inaktiv")
        let found = view.plansToReactivateOnDiscard(otherActivePlanIDsAtOpen: [otherAtOpen], amongCandidates: [planA, planB])
        XCTAssertEqual(found.map(\.persistentModelID), [planA.persistentModelID])

        found.forEach { $0.isActive = true }
        XCTAssertTrue(planA.isActive)
        XCTAssertFalse(planB.isActive)
    }

    /// Korrektur V3: wurde der andere Plan waehrend der Sitzung nie
    /// angefasst, ist die Reaktivierung ein folgenloses No-Op (schon aktiv).
    func testPlanToReactivateOnDiscardIsNoOpWhenOtherStillActive() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let planA = TrainingPlan(name: "A", weeks: 8, isActive: true, targetEnvironment: .gym)
        let planB = TrainingPlan(name: "B", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(planA)
        ctx.insert(planB)

        let view = PlanEditorView(plan: planB)
        let found = view.plansToReactivateOnDiscard(otherActivePlanIDsAtOpen: [planA.persistentModelID], amongCandidates: [planA, planB])
        XCTAssertEqual(found.map(\.persistentModelID), [planA.persistentModelID])
        XCTAssertTrue(found.first?.isActive ?? false, "A war die ganze Zeit aktiv - Reaktivierung ist ein No-Op")
    }

    /// Korrektur V3: war dieser Plan beim Oeffnen selbst schon aktiv (oder
    /// gar keiner), gibt es keinen "anderen Plan" zu reaktivieren.
    func testPlanToReactivateOnDiscardReturnsNilWhenNoOtherPlanWasActiveAtOpen() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Solo", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)
        let view = PlanEditorView(plan: plan)
        XCTAssertTrue(view.plansToReactivateOnDiscard(otherActivePlanIDsAtOpen: [], amongCandidates: [plan]).isEmpty)
    }

    /// Korrektur post-Review (Finding 2): `otherActivePlanIDsAtOpen == []`
    /// (kein anderer Plan war beim Oeffnen aktiv) darf NICHT als dirty
    /// gelten. Der urspruengliche `other?.isActive != true`-Vergleich liefert
    /// bei `nil` faelschlich `true` und markiert einen nie angefassten,
    /// inaktiven Plan als dirty.
    func testOtherActivePlanStateIsDirtyIsFalseWhenNoOtherPlanWasActiveAtOpen() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let plan = TrainingPlan(name: "Solo", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(plan)
        let view = PlanEditorView(plan: plan)
        XCTAssertFalse(view.otherActivePlanStateIsDirty(otherActivePlanIDsAtOpen: [], amongCandidates: [plan]))
    }

    /// Korrektur V3 (Regressionsschutz nach Finding-2-Fix): die eigentliche
    /// An-Aus-Toggle-Sequenz muss weiterhin als dirty erkannt werden.
    func testOtherActivePlanStateIsDirtyDetectsOnOffToggleSequence() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let planA = TrainingPlan(name: "A", weeks: 8, isActive: true, targetEnvironment: .gym)
        let planB = TrainingPlan(name: "B", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(planA)
        ctx.insert(planB)

        let view = PlanEditorView(plan: planB)
        let otherAtOpen = planA.persistentModelID

        planA.isActive = false
        planB.isActive = true
        planB.isActive = false

        XCTAssertTrue(view.otherActivePlanStateIsDirty(otherActivePlanIDsAtOpen: [otherAtOpen], amongCandidates: [planA, planB]))
    }

    /// Korrektur post-Review (Finding 2): blieb der andere Plan die ganze
    /// Zeit aktiv, ist das ein folgenloses No-Op, nicht dirty.
    func testOtherActivePlanStateIsDirtyIsFalseWhenOtherStillActive() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let planA = TrainingPlan(name: "A", weeks: 8, isActive: true, targetEnvironment: .gym)
        let planB = TrainingPlan(name: "B", weeks: 8, isActive: false, targetEnvironment: .gym)
        ctx.insert(planA)
        ctx.insert(planB)

        let view = PlanEditorView(plan: planB)
        XCTAssertFalse(view.otherActivePlanStateIsDirty(otherActivePlanIDsAtOpen: [planA.persistentModelID], amongCandidates: [planA, planB]))
    }

    // MARK: - Korrektur V4 (MeasurementView)

    /// Korrektur V4: `MeasurementFieldSnapshot` ist die Vergleichsbasis fuer
    /// `MeasurementView.isDirty` — Grundvertrag wie bei den anderen drei
    /// Snapshot-Structs: identischer Feldstand ist gleich, ein veraendertes
    /// Feld macht sie ungleich. Der eigentliche Bug (Haken oben rechts rief
    /// nie `save(profile:)` auf, sondern togglete nur einen Lese-/Editier-
    /// Modus) war reine View-Verdrahtung ohne `@Query`/`@Environment`-freie
    /// Pure-Logic-Stelle und bleibt deshalb — wie die View-seitige
    /// Verdrahtung generell (siehe Datei-Header) — nur per echtem Geraete-/
    /// Simulator-Test verifizierbar: dort muss geprueft werden, dass der
    /// Haken beim Bearbeiten einer bestehenden Messung tatsaechlich
    /// speichert (keine neue Zeile, Werte bleiben nach erneutem Oeffnen).
    func testMeasurementFieldSnapshotEquatableContract() {
        let a = MeasurementFieldSnapshot(weightKg: 82.5, neckCm: 38, waistCm: 85, hipCm: nil, shoulderCm: 110, chestCm: 100, bicepsCm: 35, thighCm: 55, calfCm: 38)
        let sameValues = MeasurementFieldSnapshot(weightKg: 82.5, neckCm: 38, waistCm: 85, hipCm: nil, shoulderCm: 110, chestCm: 100, bicepsCm: 35, thighCm: 55, calfCm: 38)
        XCTAssertEqual(a, sameValues)

        var changed = a
        changed.weightKg = 83.0
        XCTAssertNotEqual(a, changed)
    }

    /// Korrektur V4: der Default-Init (verwendet von `fieldsAtOpen`, bevor
    /// der Edit-Mode-Prefill gelaufen ist) muss parameterlos aufrufbar sein
    /// und alle Felder auf `nil` setzen.
    func testMeasurementFieldSnapshotDefaultInitIsAllNil() {
        let snapshot = MeasurementFieldSnapshot()
        XCTAssertEqual(snapshot, MeasurementFieldSnapshot(
            weightKg: nil, neckCm: nil, waistCm: nil, hipCm: nil,
            shoulderCm: nil, chestCm: nil, bicepsCm: nil, thighCm: nil, calfCm: nil
        ))
    }

    // MARK: - Modul-3-Audit: Workout-Lifecycle Loeschungs-Race
    //
    // Gleiche Crash-Klasse wie PlanEditorView/DayEditorView (PR #54/#56,
    // siehe oben): `WorkoutRootView`s `.navigationDestination(for:
    // ActiveSessionRoute.self)` haelt ActiveWorkoutView/TimedWorkoutPlayerView
    // ueber Tab-Wechsel am Leben, waehrend z.B. `DashboardView.
    // discardOtherOpenSessionsAndStartNew()` oder `DayEditorView.
    // discardOpenSessionAndStartNew()` die zugrunde liegende WorkoutSession
    // extern loescht. Jede View bekommt denselben computed-property-Guard
    // (`isSessionStillValid`/`isExerciseStillValid`), aus denselben zwei
    // Gruenden wie beim Plan/Day-Fix: (1) darf beim Konstruieren auf einer
    // bereits geloeschten Session/Exercise nicht crashen, (2) ein gecachtes
    // `let` wuerde eine Loeschung NACH der Konstruktion (z.B. TimelineView-
    // Tick) nicht erkennen - nur eine computed Property tut das zuverlaessig.

    func testActiveWorkoutViewOnDeletedSessionDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)
        try ctx.save()
        ctx.delete(session)
        try ctx.save()

        let view = ActiveWorkoutView(session: session)
        XCTAssertFalse(view.isSessionStillValid, "Eine geloeschte+gesavete Session muss als ungueltig erkannt werden")
    }

    func testActiveWorkoutViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)

        let view = ActiveWorkoutView(session: session)
        XCTAssertTrue(view.isSessionStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(session)
        try ctx.save()
        XCTAssertFalse(view.isSessionStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

    /// Deckt den Router selbst ab: `TimedWorkoutPlayerView.body` liest
    /// `session.contentSnapshotTimeFormat` noch VOR jedem Format-Switch auf
    /// AMRAPPlayerView/EMOMPlayerView/ForTimePlayerView/CircuitPlayerView/
    /// EnduranceIntervalPlayerView - der Guard hier verhindert bereits, dass
    /// irgendeiner der fuenf privaten Sub-Player je mit einer geloeschten
    /// Session konstruiert wird.
    func testTimedWorkoutPlayerViewOnDeletedSessionDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)
        try ctx.save()
        ctx.delete(session)
        try ctx.save()

        let view = TimedWorkoutPlayerView(session: session)
        XCTAssertFalse(view.isSessionStillValid, "Eine geloeschte+gesavete Session muss als ungueltig erkannt werden")
    }

    func testTimedWorkoutPlayerViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)

        let view = TimedWorkoutPlayerView(session: session)
        XCTAssertTrue(view.isSessionStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(session)
        try ctx.save()
        XCTAssertFalse(view.isSessionStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

    func testCircuitPlayerViewOnDeletedSessionDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)
        try ctx.save()
        ctx.delete(session)
        try ctx.save()

        let view = CircuitPlayerView(session: session)
        XCTAssertFalse(view.isSessionStillValid, "Eine geloeschte+gesavete Session muss als ungueltig erkannt werden")
    }

    func testCircuitPlayerViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)

        let view = CircuitPlayerView(session: session)
        XCTAssertTrue(view.isSessionStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(session)
        try ctx.save()
        XCTAssertFalse(view.isSessionStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

    func testEnduranceIntervalPlayerViewOnDeletedSessionDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)
        try ctx.save()
        ctx.delete(session)
        try ctx.save()

        let view = EnduranceIntervalPlayerView(session: session)
        XCTAssertFalse(view.isSessionStillValid, "Eine geloeschte+gesavete Session muss als ungueltig erkannt werden")
    }

    func testEnduranceIntervalPlayerViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)

        let view = EnduranceIntervalPlayerView(session: session)
        XCTAssertTrue(view.isSessionStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(session)
        try ctx.save()
        XCTAssertFalse(view.isSessionStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

    /// `WorkoutSummaryView` hatte bereits ein `isDeleted`-Flag, aber nur fuer
    /// die eigene In-View-Delete-Aktion (`deleteEntireSession()`) - dieser
    /// Guard deckt zusaetzlich die EXTERNE Loeschung ab (z.B. waehrend der
    /// Summary-Screen nach dem Finish noch offen ist und der User ueber einen
    /// anderen Tab einen Session-Konflikt aufloest).
    func testWorkoutSummaryViewOnDeletedSessionDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)
        try ctx.save()
        ctx.delete(session)
        try ctx.save()

        let view = WorkoutSummaryView(session: session)
        XCTAssertFalse(view.isSessionStillValid, "Eine geloeschte+gesavete Session muss als ungueltig erkannt werden")
    }

    func testWorkoutSummaryViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let session = WorkoutSession()
        ctx.insert(session)

        let view = WorkoutSummaryView(session: session)
        XCTAssertTrue(view.isSessionStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(session)
        try ctx.save()
        XCTAssertFalse(view.isSessionStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

    /// Als Sheet aus ActiveWorkoutView UND DayEditorView geoeffnet - anders
    /// als bei den Session-Views liest `init` hier bereits VOR dem Fix
    /// `ExerciseSnapshot.capture(from:)` (mehrere Schema-Property-Zugriffe)
    /// unguarded, daher ist der Konstruktions-Crash hier besonders direkt.
    func testExerciseEditorViewOnDeletedExerciseDoesNotCrash() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let exercise = Exercise(name: "Weg")
        ctx.insert(exercise)
        try ctx.save()
        ctx.delete(exercise)
        try ctx.save()

        let view = ExerciseEditorView(exercise: exercise)
        XCTAssertFalse(view.isExerciseStillValid, "Eine geloeschte+gesavete Uebung muss als ungueltig erkannt werden")
    }

    func testExerciseEditorViewDetectsDeletionAfterConstruction() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let exercise = Exercise(name: "Da")
        ctx.insert(exercise)

        let view = ExerciseEditorView(exercise: exercise)
        XCTAssertTrue(view.isExerciseStillValid, "beim Konstruieren noch gueltig")

        ctx.delete(exercise)
        try ctx.save()
        XCTAssertFalse(view.isExerciseStillValid, "dieselbe View-Instanz muss die Loeschung bei einem spaeteren Zugriff noch erkennen")
    }

}
#endif
