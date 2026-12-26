#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Issue #12: Tests für Restore-Lücken die `PlanEditorPersistenceTests` (UIKit-only)
/// nicht abdecken. Läuft auf macOS (SwiftData) ohne UIKit.
///
/// Bestehende Abdeckung in `PlanEditorPersistenceTests` (UIKit-Guard):
/// - Custom bodyweight aktiv bei NoEquipment ✓
/// - Custom barbell archiviert bei NoEquipment ✓
/// - Custom barbell beim Gym-Restore reaktiviert ✓
/// - nil equipment konservativ archiviert ✓
/// - Trainingshistorie erhalten ✓
/// - Preview barbell als archived ✓
/// - Preview restore als restored ✓
///
/// Neue Abdeckung hier: Restore-Pfad für nil-equipment-Archive (P0-Lücke).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class PlanEnvironmentMigratorTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private var context: ModelContext { container.mainContext }

    // MARK: - Helpers

    @discardableResult
    private func makePlan(exercises: [(name: String, equipment: Equipment?)]) -> TrainingPlan {
        let plan = TrainingPlan(name: "Test", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Tag 1", weekday: 2, type: .legs, plan: plan)
        day.generatorSequenceIndex = 1
        context.insert(day)
        for (index, item) in exercises.enumerated() {
            let ex = Exercise(
                name: item.name,
                sets: 3, repsMin: 8, repsMax: 12,
                restSeconds: 90,
                orderIndex: index,
                equipment: item.equipment,
                day: day
            )
            context.insert(ex)
        }
        return plan
    }

    private func makeArchivedExercise(
        name: String,
        equipment: Equipment?,
        in plan: TrainingPlan
    ) -> Exercise {
        let day = plan.days.first!
        let ex = Exercise(
            name: name,
            sets: 3, repsMin: 8, repsMax: 12,
            restSeconds: 90,
            orderIndex: 99,
            isArchived: true,
            archivedByEnvironmentChange: true,
            equipment: equipment,
            day: day
        )
        context.insert(ex)
        return ex
    }

    // MARK: - P0 Restore: nil-equipment-Archive sind wiederherstellbar

    /// Issue #12 P0 Kern-Fix: Custom-Exercise mit nil equipment wird konservativ
    /// archiviert (bestehender Vertrag), aber beim Rückwechsel zu Gym WIEDER
    /// aktiviert. Zuvor blockierte `?? false` in `isArchivedExerciseCompatible`
    /// den Restore — die Exercise war auf Dauer verloren.
    func testNilEquipmentArchivedExerciseIsRestoredToGym() throws {
        let plan = makePlan(exercises: [("MeinCustom-\(UUID().uuidString)", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let exercise = try XCTUnwrap(day.exercises.first)

        // Schritt 1: konservative Archivierung beim Wechsel zu NoEquipment
        let migrateResult = PlanEnvironmentMigrator.migrate(
            plan: plan, toEnvironment: .noEquipment, modelContext: context
        )
        XCTAssertTrue(exercise.isArchived, "nil-equipment → konservativ archiviert")
        XCTAssertTrue(exercise.archivedByEnvironmentChange)
        XCTAssertEqual(migrateResult.kept, 1)

        // Schritt 2: Restore zu Gym — das war der P0-Bug (Exercise blieb verloren)
        let restoreResult = PlanEnvironmentMigrator.restoreOriginals(
            plan: plan, toEnvironment: .gym, modelContext: context
        )
        XCTAssertFalse(exercise.isArchived, "nil-equipment archivierte Exercise MUSS nach Gym-Restore aktiv sein")
        XCTAssertFalse(exercise.archivedByEnvironmentChange)
        XCTAssertEqual(restoreResult.restored, 1)
    }

    /// Legacy-Daten-Szenario: Exercise wurde mit `isArchived=true,
    /// archivedByEnvironmentChange=true` aber ohne equipment gespeichert
    /// (z.B. Backup von vor dem Equipment-Feld). Restore muss trotzdem klappen.
    func testLegacyArchivedNilEquipmentExerciseIsRestoredToGym() throws {
        let plan = makePlan(exercises: [])
        let ex = makeArchivedExercise(name: "LegacyCustom-\(UUID().uuidString)", equipment: nil, in: plan)

        let result = PlanEnvironmentMigrator.restoreOriginals(
            plan: plan, toEnvironment: .gym, modelContext: context
        )

        XCTAssertFalse(ex.isArchived, "Legacy nil-equipment-Archive muss zu Gym wiederherstellbar sein")
        XCTAssertFalse(ex.archivedByEnvironmentChange)
        XCTAssertEqual(result.restored, 1)
    }

    // MARK: - Restore: System-Exercise via .keep-Pfad

    /// System-Exercise ohne noEquipment-Mapping (z.B. "Cable Seated Row") wird
    /// archiviert und beim Rückwechsel zu Gym reaktiviert.
    func testSystemExerciseKeepArchivedByEnvChangeRestoredToGym() throws {
        let plan = makePlan(exercises: [("Cable Seated Row", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let exercise = try XCTUnwrap(day.exercises.first)

        PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .noEquipment, modelContext: context)
        XCTAssertTrue(exercise.isArchived, "System-Exercise ohne noEquipment-Mapping → archiviert")

        let result = PlanEnvironmentMigrator.restoreOriginals(
            plan: plan, toEnvironment: .gym, modelContext: context
        )
        XCTAssertFalse(exercise.isArchived)
        XCTAssertEqual(result.restored, 1)
    }

    // MARK: - Preview-Konsistenz

    /// previewRestoreAll zeigt nil-equipment archivierte Exercise als restored
    /// (konsistent mit restoreOriginals-Verhalten).
    func testPreviewRestoreShowsNilEquipmentArchivedExerciseAsRestored() throws {
        let plan = makePlan(exercises: [("LegacyCustom-\(UUID().uuidString)", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let exercise = try XCTUnwrap(day.exercises.first)
        let name = exercise.name

        PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .noEquipment, modelContext: context)
        XCTAssertTrue(exercise.isArchived)

        let previews = PlanEnvironmentMigrator.previewRestoreAll(plans: [plan], toEnvironment: .gym)
        XCTAssertTrue(previews.contains { $0.restored.contains(name) },
            "nil-equipment archivierte Exercise muss in preview.restored erscheinen")
    }

    /// hasRestorableOriginals erkennt nil-equipment archivedByEnvironmentChange-Exercise.
    func testHasRestorableOriginalsForNilEquipmentLegacyArchive() throws {
        let plan = makePlan(exercises: [])
        makeArchivedExercise(name: "LegacyCustom-\(UUID().uuidString)", equipment: nil, in: plan)

        let hasRestorable = PlanEnvironmentMigrator.hasAnyRestorableOriginals(plans: [plan], forEnvironment: .gym)
        XCTAssertTrue(hasRestorable)
    }

    // MARK: - Issue #335: Ortswechsel mit Ersatz

    /// Zuhause: kein Tausch darf eine Dublette im Tag erzeugen ("Bankdruecken" und "Bankdruecken (KH)" haben
    /// denselben kuratierten Ersatz - der zweite bekommt den naechstbesten).
    func testHomeGymSwapNeverCreatesDuplicateExercisesInADay() throws {
        let plan = makePlan(exercises: [("Bench Press", nil), ("Dumbbell Bench Press", nil), ("Incline Bench Press", nil)])
        let result = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)

        let day = try XCTUnwrap(plan.days.first)
        let names = day.activeExercises.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "Dubletten im Tag: \(names)")
        XCTAssertEqual(names.count, 3, "alle drei Uebungen haben zuhause einen Ersatz")
        XCTAssertEqual(result.swapped, 3)
        XCTAssertEqual(result.kept, 0)
    }

    /// Cardio-Geraet -> Outdoor-Cardio: Cardio-Flag, Sportart und Ziele wandern mit (vorher war `isCardio` immer false).
    func testCardioMachineSwapKeepsCardioFlagsAndTargets() throws {
        let plan = makePlan(exercises: [("Treadmill", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let treadmill = try XCTUnwrap(day.exercises.first)
        treadmill.isCardio = true
        treadmill.targetDurationMinutes = 30
        treadmill.targetDistanceKm = 4.5

        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)

        XCTAssertTrue(treadmill.isArchived)
        let run = try XCTUnwrap(day.activeExercises.first)
        XCTAssertEqual(run.name, "Easy Run")
        XCTAssertTrue(run.isCardio)
        XCTAssertEqual(run.targetDurationMinutes, 30)
        XCTAssertEqual(run.targetDistanceKm, 4.5)
        XCTAssertEqual(run.enduranceSportKind, .running)
        XCTAssertTrue(run.swappedFromOriginal === treadmill)
    }

    /// Studio -> Zuhause -> Studio: das Original kommt zurueck.
    func testHomeGymSwapIsRestoredWhenSwitchingBackToGym() throws {
        let plan = makePlan(exercises: [("Leg Press", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let original = try XCTUnwrap(day.exercises.first)

        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)
        XCTAssertTrue(original.isArchived)
        let replacement = try XCTUnwrap(day.activeExercises.first)
        XCTAssertNotEqual(replacement.name, "Leg Press")

        let restored = PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        XCTAssertEqual(restored.restored, 1)
        XCTAssertFalse(original.isArchived)
    }

    /// Die Vorschau zeigt genau die Ersatzuebungen, die die Migration danach anlegt.
    func testPreviewMatchesMigrationForHomeGym() throws {
        let plan = makePlan(exercises: [("Bench Press", nil), ("Dumbbell Bench Press", nil), ("Cable Pulldown", nil)])
        let previewed = try XCTUnwrap(PlanEnvironmentMigrator.previewMigrateAll(plans: [plan], toEnvironment: .homeGym).first)
            .swaps.map(\.replacement)

        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)

        let day = try XCTUnwrap(plan.days.first)
        XCTAssertEqual(Set(previewed), Set(day.activeExercises.map(\.name)))
        XCTAssertEqual(previewed.count, 3)
    }

    // MARK: - Ueber zwei Ortswechsel zurueck

    /// Der Heim-Ersatz (Band Curls) hat ohne Geraete keine Alternative und wird ausgeblendet.
    func testOriginalComesBackAfterItsHomeReplacementWasHidden() throws {
        try assertOriginalSurvivesTheRoundTrip("Barbell Curl")
    }

    /// Beide Wechsel finden einen Ersatz (Goblet Squat, dann Bodyweight Squat).
    func testOriginalComesBackAfterTwoReplacements() throws {
        try assertOriginalSurvivesTheRoundTrip("Back Squat")
    }

    private func assertOriginalSurvivesTheRoundTrip(_ name: String) throws {
        let plan = makePlan(exercises: [(name, nil)])
        let day = try XCTUnwrap(plan.days.first)
        let original = try XCTUnwrap(day.exercises.first)

        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)
        try context.save()
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .noEquipment, modelContext: context)
        try context.save()
        XCTAssertTrue(original.isArchived)
        XCTAssertTrue(PlanEnvironmentMigrator.hasRestorableOriginals(plan: plan, forEnvironment: .gym))
        let preview = try XCTUnwrap(PlanEnvironmentMigrator.previewRestoreAll(plans: [plan], toEnvironment: .gym).first)
        XCTAssertEqual(preview.swaps.map(\.replacement) + preview.restored, [name])

        let result = PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(result.restored, 1)
        XCTAssertEqual(day.activeExercises.map(\.name), [name])
        XCTAssertEqual(day.exercises.count, 1, "keine verwaisten Ersatz-Zeilen")
    }

    /// "Fuer alle anpassen" hin und zurueck (Audit N1-08): der andere Plan bekommt sein Original wieder.
    func testSyncingOtherPlansRestoresThemOnTheWayBack() throws {
        let plan = makePlan(exercises: [("Back Squat", nil)])
        let day = try XCTUnwrap(plan.days.first)

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .noEquipment, modelContext: context)
        try context.save()
        XCTAssertEqual(day.activeExercises.map(\.name), ["Bodyweight Squat"])

        let outcome = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(outcome.result.restored, 1)
        XCTAssertEqual(day.activeExercises.map(\.name), ["Back Squat"])
        XCTAssertEqual(plan.targetEnvironment, .gym)
    }

    /// Ein Plan, der den Ort gar nicht wechselt, holt nichts zurueck - auch nicht, was die Geraete-Anpassung ausblendete.
    func testSyncingDoesNotRestoreAPlanThatKeepsItsLocation() throws {
        let plan = makePlan(exercises: [("Leg Press", nil)])
        let hidden = makeArchivedExercise(name: "Meine Curls", equipment: .dumbbell, in: plan)

        XCTAssertFalse(PlanEnvironmentMigrator.shouldRestore(plan: plan, toEnvironment: .gym))
        let outcome = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(outcome.result.restored, 0)
        XCTAssertTrue(hidden.isArchived)
    }

    /// Ein Plan mit etwas zum Zurueckholen darf nicht dazu fuehren, dass die anderen nur umgestempelt werden.
    func testEachPlanIsRestoredOrAdaptedOnItsOwn() throws {
        let restorable = makePlan(exercises: [("Goblet Squat", nil)])
        _ = PlanEnvironmentMigrator.migrateAll(plans: [restorable], toEnvironment: .noEquipment, modelContext: context)
        try context.save()
        let studio = makePlan(exercises: [("Back Squat", nil)])
        let plans = [restorable, studio]

        let previews = PlanEnvironmentMigrator.previewRestoreOrMigrateAll(plans: plans, toEnvironment: .homeGym)
        XCTAssertEqual(previews.count, 2)

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: plans, toEnvironment: .homeGym, modelContext: context)
        try context.save()

        XCTAssertEqual(restorable.days.flatMap(\.activeExercises).map(\.name), ["Goblet Squat"])
        XCTAssertEqual(studio.days.flatMap(\.activeExercises).map(\.name), ["Goblet Squat"])
        XCTAssertEqual(plans.map(\.targetEnvironment), [.homeGym, .homeGym])
    }

    /// Die Wiederherstellen-Frage darf in einem Plan ohne etwas zum Zurueckholen nichts ausblenden, was der Ort hat -
    /// auch keine im Katalog stillgelegte Uebung und keine eigene ohne Geraeteangabe.
    func testAPlanWithNothingToRestoreKeepsWhatTheLocationCanStillDo() throws {
        let plan = makePlan(exercises: [("Smith Machine Leg Press", nil), ("Eigene ohne Angabe", nil)])
        plan.targetEnvironment = .homeGym
        let day = try XCTUnwrap(plan.days.first)

        XCTAssertFalse(PlanEnvironmentMigrator.shouldRestore(plan: plan, toEnvironment: .gym))
        XCTAssertTrue(PlanEnvironmentMigrator.previewRestoreOrMigrateAll(plans: [plan], toEnvironment: .gym).isEmpty)
        let outcome = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(outcome.result.kept, 0)
        // SwiftData liefert die Beziehung ohne feste Reihenfolge, die steht in orderIndex.
        XCTAssertEqual(day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }.map(\.name),
                       ["Smith Machine Leg Press", "Eigene ohne Angabe"])
        XCTAssertEqual(plan.targetEnvironment, .gym)
    }

    /// Beim Wechsel an einen schlechter ausgestatteten Ort: zurueckholen, was passt, und den Rest anpassen.
    func testRestoringAlsoAdaptsWhatDoesNotFit() throws {
        let plan = makePlan(exercises: [("Leg Press", nil)])
        let curls = makeArchivedExercise(name: "Meine Curls", equipment: .dumbbell, in: plan)
        XCTAssertTrue(PlanEnvironmentMigrator.hasRestorableOriginals(plan: plan, forEnvironment: .homeGym))

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .homeGym, modelContext: context)
        try context.save()

        let day = try XCTUnwrap(plan.days.first)
        XCTAssertFalse(curls.isArchived)
        XCTAssertFalse(day.activeExercises.map(\.name).contains("Leg Press"))
        XCTAssertEqual(day.activeExercises.count, 2)
    }

    /// Eine im Tageseditor ohne Ortspruefung ergaenzte Geraeteuebung darf die Originale nicht blockieren.
    func testAnExerciseThatDoesNotFitDoesNotBlockTheOriginals() throws {
        let plan = makePlan(exercises: [("Goblet Squat", nil)])
        plan.targetEnvironment = .homeGym
        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .noEquipment, modelContext: context)
        try context.save()
        let day = try XCTUnwrap(plan.days.first)
        let machine = Exercise(name: "Meine Maschine", orderIndex: 1, equipment: .machine, day: day)
        context.insert(machine)
        try context.save()

        let preview = try XCTUnwrap(PlanEnvironmentMigrator.previewRestoreOrMigrateAll(plans: [plan], toEnvironment: .homeGym).first)
        XCTAssertEqual(preview.swaps.map(\.replacement), ["Goblet Squat"])
        XCTAssertEqual(preview.archived, ["Meine Maschine"])

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .homeGym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.map(\.name), ["Goblet Squat"])
        XCTAssertTrue(machine.isArchived)
        XCTAssertTrue(machine.archivedByEnvironmentChange)
    }

    /// Ohne Geraeteangabe zaehlt eine eigene Uebung beim Zurueckholen als passend: die Anpassung danach darf sie nicht
    /// gleich wieder ausblenden.
    func testRestoredExerciseWithoutEquipmentIsNotHiddenAgain() throws {
        let plan = makePlan(exercises: [])
        plan.targetEnvironment = .noEquipment
        let own = makeArchivedExercise(name: "Eigene ohne Angabe", equipment: nil, in: plan)

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .homeGym, modelContext: context)
        try context.save()

        XCTAssertFalse(own.isArchived)
    }

    /// Einstellungen: Ort "beibehalten", dann die Geraete-Anpassung - der Plan bleibt als Studio gespeichert. Zurueck
    /// ins Studio holt die Originale trotzdem, weil sich der Ort im Profil aendert.
    func testMovingTheProfileBackRestoresAPlanAdaptedInPlace() throws {
        let plan = makePlan(exercises: [("Back Squat", nil)])
        let day = try XCTUnwrap(plan.days.first)
        var kettlebellOnly = UserEquipmentProfile()
        kettlebellOnly.availability[.kettlebell] = .available
        kettlebellOnly.confirmRemainingAsUnavailable()
        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnly,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))
        XCTAssertEqual(PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context), 1)
        try context.save()
        XCTAssertEqual(plan.targetEnvironment, .gym, "Vorbedingung: die Anpassung aendert den Ort nicht")

        let previews = PlanEnvironmentMigrator.previewRestoreOrMigrateAll(
            plans: [plan], toEnvironment: .gym, profileMovedFrom: .homeGym)
        XCTAssertEqual(previews.first?.swaps.map(\.replacement), ["Back Squat"])

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(
            plans: [plan], toEnvironment: .gym, profileMovedFrom: .homeGym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.map(\.name), ["Back Squat"])
    }

    /// Die geloeschte Ersatz-Zeile liegt bis zum Speichern noch im Tag: sie darf nicht wieder als Angebot auftauchen.
    func testADeletedReplacementIsNotOfferedAgainBeforeSaving() throws {
        let plan = makePlan(exercises: [("Barbell Bent-Over Row", nil)])
        let day = try XCTUnwrap(plan.days.first)
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)
        try context.save()
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .noEquipment, modelContext: context)
        try context.save()
        XCTAssertTrue(day.activeExercises.isEmpty, "Vorbedingung: ohne Geraete wird ausgeblendet")

        // Plan-Editor: das Wiederherstellen speichert nicht selbst.
        _ = PlanEnvironmentMigrator.restoreAndAdapt(plan: plan, toEnvironment: .gym, modelContext: context)

        XCTAssertFalse(PlanEnvironmentMigrator.hasRestorableOriginals(plan: plan, forEnvironment: .homeGym))
    }

    /// Tageseditor, "Plan umstellen": bringt das Zurueckholen die gewaehlte Uebung schon, kommt sie nicht doppelt.
    func testSwitchingThePlanForAPickReportsThatTheRestoreBroughtIt() throws {
        let plan = makePlan(exercises: [("Back Squat", nil), ("Barbell Curl", nil)])
        let day = try XCTUnwrap(plan.days.first)
        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .homeGym, modelContext: context)
        try context.save()
        let template = try insertCatalogTemplate(
            slug: try XCTUnwrap(ExerciseLibraryData.byName["Back Squat"]).slug)

        let outcome = PlanEnvironmentMigrator.switchPlan(
            plan, toEnvironment: .gym, adding: template, to: day, modelContext: context)

        XCTAssertTrue(outcome.broughtPick)
        XCTAssertEqual(outcome.result.restored, 2)
        XCTAssertEqual(plan.targetEnvironment, .gym)
    }

    /// Die gewaehlte Uebung legt der Aufrufer an: setzte der Migrator sie selbst als Ersatz ein, loeschte das spaetere
    /// Zurueckholen die Wahl des Nutzers.
    func testSwitchingThePlanDoesNotTurnThePickIntoASubstitute() throws {
        let plan = makePlan(exercises: [("Back Squat", nil)])
        plan.targetEnvironment = .noEquipment
        let day = try XCTUnwrap(plan.days.first)
        let goblet = try insertCatalogTemplate(slug: try XCTUnwrap(ExerciseLibraryData.byName["Goblet Squat"]).slug)

        let outcome = PlanEnvironmentMigrator.switchPlan(
            plan, toEnvironment: .homeGym, adding: goblet, to: day, modelContext: context)

        XCTAssertFalse(outcome.broughtPick)
        XCTAssertFalse(day.activeExercises.contains { $0.name == "Goblet Squat" })
        XCTAssertEqual(plan.targetEnvironment, .homeGym)
    }

    /// Dasselbe auf dem Weg ueber das Wiederherstellen.
    func testSwitchingWithARestoreDoesNotTurnThePickIntoASubstitute() throws {
        let plan = makePlan(exercises: [("Back Squat", nil), ("Dumbbell Curl", nil)])
        plan.targetEnvironment = .noEquipment
        let day = try XCTUnwrap(plan.days.first)
        let curl = try XCTUnwrap(day.exercises.first { $0.name == "Dumbbell Curl" })
        curl.isArchived = true
        curl.archivedByEnvironmentChange = true
        let goblet = try insertCatalogTemplate(slug: try XCTUnwrap(ExerciseLibraryData.byName["Goblet Squat"]).slug)

        let outcome = PlanEnvironmentMigrator.switchPlan(
            plan, toEnvironment: .homeGym, adding: goblet, to: day, modelContext: context)

        XCTAssertEqual(outcome.result.restored, 1)
        XCTAssertFalse(curl.isArchived)
        XCTAssertFalse(outcome.broughtPick)
        XCTAssertFalse(day.activeExercises.contains { $0.name == "Goblet Squat" })
    }

    /// Eine Wahl, die die Umstellung nicht selbst bringt, legt der Aufrufer weiterhin an - auch wenn sie schon da war.
    func testSwitchingThePlanForANewPickLeavesAddingToTheCaller() throws {
        let plan = makePlan(exercises: [("Goblet Squat", nil)])
        plan.targetEnvironment = .homeGym
        let day = try XCTUnwrap(plan.days.first)
        let press = try insertCatalogTemplate(slug: try XCTUnwrap(ExerciseLibraryData.byName["Leg Press"]).slug)
        let goblet = try insertCatalogTemplate(slug: try XCTUnwrap(ExerciseLibraryData.byName["Goblet Squat"]).slug)

        XCTAssertFalse(PlanEnvironmentMigrator.switchPlan(
            plan, toEnvironment: .gym, adding: press, to: day, modelContext: context).broughtPick)
        XCTAssertFalse(PlanEnvironmentMigrator.switchPlan(
            plan, toEnvironment: .gym, adding: goblet, to: day, modelContext: context).broughtPick)
    }

    /// Ein "nur dieses Training"-Austausch verweist auf die Ersatz-Zeile, die der Restore loescht.
    func testRestoreRelinksAWorkoutOnlySwapToTheReturningExercise() throws {
        let plan = makePlan(exercises: [("Leg Press", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let original = try XCTUnwrap(day.exercises.first)
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)
        let replacement = try XCTUnwrap(day.activeExercises.first)
        let workoutOnly = Exercise(
            name: "Bodyweight Squat",
            orderIndex: replacement.orderIndex,
            isArchived: true,
            swappedFromOriginal: replacement,
            day: day
        )
        context.insert(workoutOnly)
        try context.save()

        _ = PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.map(\.name), ["Leg Press"])
        XCTAssertTrue(workoutOnly.swappedFromOriginal === original)
        XCTAssertTrue(workoutOnly.isArchived)
    }

    // MARK: - Nichts doppelt

    /// Ausgeblendet und dann von Hand neu angelegt: das Zurueckholen stellt die alte Zeile nicht daneben.
    func testRestoreSkipsWhatTheDayAlreadyShows() throws {
        let plan = makePlan(exercises: [("Cable Curl", .cable)])
        makeArchivedExercise(name: "Cable Curl", equipment: .cable, in: plan)
        try context.save()

        XCTAssertFalse(PlanEnvironmentMigrator.hasRestorableOriginals(plan: plan, forEnvironment: .gym))
        XCTAssertTrue(PlanEnvironmentMigrator.previewRestoreOrMigrateAll(
            plans: [plan], toEnvironment: .gym, profileMovedFrom: .homeGym).isEmpty)

        _ = PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        let day = try XCTUnwrap(plan.days.first)
        XCTAssertEqual(day.activeExercises.map(\.name), ["Cable Curl"])
    }

    /// Dasselbe mit Ortswechsel dazwischen: die neu angelegte Zeile wird ersetzt und kommt allein zurueck.
    func testAHandAddedCopyDoesNotReturnTwiceAfterALocationRoundTrip() throws {
        let plan = makePlan(exercises: [("Cable Curl", .cable)])
        makeArchivedExercise(name: "Cable Curl", equipment: .cable, in: plan)
        try context.save()
        let day = try XCTUnwrap(plan.days.first)

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .homeGym, modelContext: context)
        try context.save()
        XCTAssertEqual(day.activeExercises.map(\.name), ["Hammer Curl"])
        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.map(\.name), ["Cable Curl"])
    }

    /// Ersetzt, von Hand wieder angelegt, dann noch ein Wechsel: die Uebung kommt trotzdem nur einmal zurueck. Die
    /// Zeile einer Einheit mit Tausch "nur heute" behaelt dabei ihren Verweis.
    func testAHandAddedCopyOfAReplacedExerciseReturnsOnce() throws {
        let plan = makePlan(exercises: [("Barbell Curl", .barbell)])
        let day = try XCTUnwrap(plan.days.first)
        let older = try XCTUnwrap(day.exercises.first)
        let todayOnly = Exercise(name: "Hammer Curl", orderIndex: 0, isArchived: true, swappedFromOriginal: older,
                                 day: day)
        context.insert(todayOnly)
        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .homeGym, modelContext: context)
        try context.save()
        XCTAssertNotEqual(day.activeExercises.map(\.name), ["Barbell Curl"], "Vorbedingung")
        context.insert(Exercise(name: "Barbell Curl", orderIndex: 1, equipment: .barbell, day: day))
        try context.save()

        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .noEquipment, modelContext: context)
        try context.save()
        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(plans: [plan], toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.filter { $0.name == "Barbell Curl" }.count, 1)
        XCTAssertTrue(todayOnly.swappedFromOriginal === older)
    }

    /// Ohne Zutun des Nutzers: die ausgeblendete Uebung wird spaeter Ersatz fuer eine andere. Zurueck kommt sie einmal,
    /// und im Studio steht wieder der ganze Plan.
    func testAHiddenExerciseThatBecameASubstituteReturnsOnce() throws {
        let plan = makePlan(exercises: [("Goblet Squat", nil), ("Leg Extension", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let goblet = try XCTUnwrap(day.exercises.first { $0.name == "Goblet Squat" })
        goblet.isArchived = true
        goblet.archivedByEnvironmentChange = true
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)
        try context.save()
        XCTAssertEqual(day.activeExercises.map(\.name), ["Goblet Squat"], "Vorbedingung")
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .noEquipment, modelContext: context)
        try context.save()

        _ = PlanEnvironmentMigrator.restoreAndAdapt(plan: plan, toEnvironment: .homeGym, modelContext: context)
        try context.save()
        XCTAssertEqual(day.activeExercises.map(\.name), ["Goblet Squat"])

        _ = PlanEnvironmentMigrator.restoreAndAdapt(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()
        XCTAssertEqual(day.activeExercises.map(\.name).sorted(), ["Goblet Squat", "Leg Extension"])
    }

    /// Zweimal dieselbe Uebung ist erlaubt (der Tageseditor legt sie an): beide kommen zurueck, je Tag gezaehlt.
    func testADeliberatePairAndTheSameExerciseOnAnotherDayBothReturn() throws {
        let plan = makePlan(exercises: [("Back Squat", nil), ("Back Squat", nil)])
        let first = try XCTUnwrap(plan.days.first)
        let second = TrainingDay(name: "Tag 2", weekday: 4, type: .legs, plan: plan)
        context.insert(second)
        context.insert(Exercise(name: "Back Squat", orderIndex: 0, day: second))
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .noEquipment, modelContext: context)
        try context.save()

        _ = PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(first.activeExercises.map(\.name), ["Back Squat", "Back Squat"])
        XCTAssertEqual(second.activeExercises.map(\.name), ["Back Squat"])
    }

    // MARK: - Issue 336: Zuordnung ueber die stabile Vorlage statt ueber den Namen

    /// Katalog-Vorlage wie vom `LibrarySeeder` angelegt (Key aus dem Katalog).
    @discardableResult
    private func insertCatalogTemplate(slug: ExerciseSlug) throws -> ExerciseTemplate {
        let spec = try XCTUnwrap(ExerciseLibraryData.bySlug[slug])
        let template = ExerciseTemplate(
            name: spec.name, equipment: spec.equipment, primaryMuscle: spec.primaryMuscle,
            localizationKey: spec.localizationKey)
        context.insert(template)
        return template
    }

    /// Eine Bench-Press-Zeile, deren gespeicherter Name der Katalog nicht kennt (nur die Vorlagen-ID haelt sie am Eintrag).
    private func makeBenchPressRowWithUnknownName() throws -> (plan: TrainingPlan, day: TrainingDay, row: Exercise) {
        let template = try insertCatalogTemplate(slug: "benchpress")
        let plan = makePlan(exercises: [("Flachbank (alter Eintrag)", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let row = try XCTUnwrap(day.exercises.first)
        row.exerciseTemplateID = template.id
        return (plan, day, row)
    }

    /// Realer Bug: eine Zeile mit gesetzter, aber verwaister `exerciseTemplateID`
    /// (Vorlage z.B. von `LibrarySeeder.deduplicateTemplatesIfNeeded` geloescht)
    /// wurde VORHER pauschal als `.custom` eingestuft — ohne `equipment` also
    /// immer archiviert statt ersetzt, UNABHAENGIG vom tatsaechlichen
    /// Equipment-Bedarf. Nach dem Fix identifiziert der Name-Fallback die Zeile
    /// weiterhin als Katalog-Eintrag und der Orts-Wechsel ersetzt sie korrekt.
    func testExerciseWithOrphanedTemplateIDIsSwappedNotArchived() throws {
        let staleTemplate = try insertCatalogTemplate(slug: "benchpress")
        let plan = makePlan(exercises: [("Bench Press", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let row = try XCTUnwrap(day.exercises.first)
        row.exerciseTemplateID = staleTemplate.id

        // Simuliert einen spaeteren App-Start: deduplicateTemplatesIfNeeded
        // loescht die Vorlage, auf die diese ID zeigt (die ID bleibt als
        // Skalar bestehen, siehe `Exercise.exerciseTemplateID`-Doku).
        context.delete(staleTemplate)
        try context.save()
        XCTAssertEqual(row.catalogIdentity(in: context), .catalog(slug: "benchpress"),
                       "verwaiste ID identifiziert den Katalogeintrag ueber den Namen weiter eindeutig")

        guard case .swap(let expected) = ExerciseLibraryData.resolveAlternative(forExerciseName: "Bench Press", targetEnvironment: .homeGym) else {
            return XCTFail("Testaufbau: 'Bench Press' sollte fuer homeGym einen Ersatz haben")
        }
        let result = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)

        XCTAssertEqual(result.swapped, 1, "verwaiste ID darf nicht mehr pauschal archivieren")
        XCTAssertEqual(result.kept, 0)
        XCTAssertEqual(day.activeExercises.map(\.name), [expected.name])
    }

    /// Wiederherstellungs-Pfad fuer bereits VOR diesem Fix betroffene Plaene:
    /// eine Zeile, die wegen der verwaisten ID faelschlich archiviert wurde,
    /// muss beim Zurueckwechseln zu Gym wiederkommen — und danach, mit dem
    /// Fix, beim erneuten Wechsel zu Home Gym den kuratierten Ersatz statt
    /// erneuter Archivierung bekommen. Kein Nutzer-Datenverlust, auch
    /// rueckwirkend fuer schon betroffene Plaene.
    func testArchivedOrphanedRowIsRestoredToGymThenCorrectlySwappedOnNextHomeGymSwitch() throws {
        let staleTemplate = try insertCatalogTemplate(slug: "benchpress")
        let plan = makePlan(exercises: [("Bench Press", nil)])
        let day = try XCTUnwrap(plan.days.first)
        let row = try XCTUnwrap(day.exercises.first)
        row.exerciseTemplateID = staleTemplate.id
        context.delete(staleTemplate)
        try context.save()

        // Pre-Fix-Zustand nachstellen: die Zeile wurde archiviert, ohne Ersatz
        // (der reale Bug-Zustand, den betroffene Bestandsplaene heute zeigen).
        row.isArchived = true
        row.archivedByEnvironmentChange = true

        let restored = PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        XCTAssertEqual(restored.restored, 1, "bereits archivierte Zeile muss beim Zurueckwechseln zu Gym wiederkommen")
        XCTAssertFalse(row.isArchived)

        guard case .swap(let expected) = ExerciseLibraryData.resolveAlternative(forExerciseName: "Bench Press", targetEnvironment: .homeGym) else {
            return XCTFail("Testaufbau: 'Bench Press' sollte fuer homeGym einen Ersatz haben")
        }
        let afterFix = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)

        XCTAssertEqual(afterFix.swapped, 1, "erneuter Wechsel zu Home Gym muss jetzt ersetzen statt wieder zu archivieren")
        XCTAssertEqual(day.activeExercises.map(\.name), [expected.name])
    }

    /// Vorher: Name unbekannt -> kein Eintrag -> `.keep` -> die Uebung wurde archiviert statt ersetzt.
    func testCatalogRowIsSwappedViaItsTemplateEvenWhenTheStoredNameIsUnknown() throws {
        let (plan, day, row) = try makeBenchPressRowWithUnknownName()
        guard case .swap(let expected) = ExerciseLibraryData.resolveAlternative(forExerciseName: "Bench Press", targetEnvironment: .homeGym) else {
            return XCTFail("Bench Press braucht zuhause einen Ersatz")
        }

        let result = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)

        XCTAssertEqual(result.swapped, 1)
        XCTAssertEqual(result.kept, 0)
        XCTAssertTrue(row.isArchived)
        XCTAssertEqual(day.activeExercises.map(\.name), [expected.name])
    }

    /// Der Rueckweg findet das Original ebenfalls ueber die Vorlage; vorher blieb es dauerhaft archiviert.
    func testCatalogOriginalWithUnknownNameIsRestoredViaItsTemplate() throws {
        let (plan, _, row) = try makeBenchPressRowWithUnknownName()
        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)
        XCTAssertTrue(row.isArchived)

        let restored = PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)

        XCTAssertEqual(restored.restored, 1)
        XCTAssertFalse(row.isArchived)
    }

    /// "Push-Up" liegt unter seinem alten deutschen Namen im Tag; der kuratierte Ersatz fuer Bench Press waere derselbe
    /// Eintrag. Vorher verglich die Dubletten-Sperre Namen und erzeugte ihn trotzdem ein zweites Mal.
    func testRowWithLegacyNameBlocksItsOwnReplacementInTheSameDay() throws {
        let legacyPushUp = try XCTUnwrap(ExerciseLegacyNames.canonicalByLegacyName.first { $0.value == "Push-Up" }?.key)
        let plan = makePlan(exercises: [("Bench Press", nil), (legacyPushUp, nil)])
        let previewed = try XCTUnwrap(PlanEnvironmentMigrator.previewMigrateAll(plans: [plan], toEnvironment: .homeGym).first)
            .swaps.map(\.replacement)

        _ = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)

        let day = try XCTUnwrap(plan.days.first)
        let slugs = day.activeExercises.compactMap { ExerciseLibraryData.byName[$0.name]?.slug }
        XCTAssertEqual(slugs.count, Set(slugs).count, "derselbe Eintrag zweimal im Tag: \(day.activeExercises.map(\.name))")
        let created = day.activeExercises.filter { $0.swappedFromOriginal != nil }.map(\.name)
        XCTAssertEqual(Set(previewed), Set(created), "Vorschau und Migration muessen dasselbe zeigen")
    }

    /// Eine eigene Uebung mit Katalognamen bleibt eine eigene (Namenskollision), egal wie sie heisst.
    func testCustomRowWithACatalogNameStaysCustom() throws {
        let custom = ExerciseTemplate(name: "Bench Press", equipment: .barbell, primaryMuscle: .chest, isCustom: true)
        context.insert(custom)
        let plan = makePlan(exercises: [("Bench Press", .barbell)])
        let row = try XCTUnwrap(plan.days.first?.exercises.first)
        row.exerciseTemplateID = custom.id

        XCTAssertEqual(row.catalogIdentity(in: context), .custom)
        let result = PlanEnvironmentMigrator.migrate(plan: plan, toEnvironment: .homeGym, modelContext: context)
        XCTAssertEqual(result.swapped, 0, "eigene Uebung: eigenes equipment-Feld entscheidet, kein Katalog-Ersatz")
        XCTAssertEqual(result.kept, 1)
    }

    func testCatalogIdentityResolvesTemplateBeforeName() throws {
        let legacyBenchPress = try XCTUnwrap(ExerciseLegacyNames.canonicalByLegacyName.first { $0.value == "Bench Press" }?.key)
        func row(_ name: String, template: ExerciseTemplate? = nil, templateID: UUID? = nil) -> Exercise {
            let exercise = Exercise(name: name, exerciseTemplateID: template?.id ?? templateID)
            context.insert(exercise)
            return exercise
        }
        let system = try insertCatalogTemplate(slug: "benchpress")
        let withoutKey = ExerciseTemplate(name: "Bench Press", equipment: .barbell, primaryMuscle: .chest)
        let unresolvable = ExerciseTemplate(name: "Mystery Move", equipment: .barbell, primaryMuscle: .chest, localizationKey: "exercise.name.mystery")
        context.insert(withoutKey)
        context.insert(unresolvable)

        // Ohne Vorlagen-ID entscheidet der Name, auch ein alter deutscher.
        XCTAssertEqual(row("Bench Press").catalogIdentity(in: context), .catalog(slug: "benchpress"))
        XCTAssertEqual(row(legacyBenchPress).catalogIdentity(in: context), .catalog(slug: "benchpress"))
        XCTAssertEqual(row("Gibt es nicht").catalogIdentity(in: context), .custom)
        // Mit Vorlagen-ID entscheidet die Vorlage, nicht der Zeilenname.
        XCTAssertEqual(row("Gibt es nicht", template: system).catalogIdentity(in: context), .catalog(slug: "benchpress"))
        XCTAssertEqual(row("Gibt es nicht", template: withoutKey).catalogIdentity(in: context), .catalog(slug: "benchpress"), "aeltere Installation ohne Key: Name der Vorlage")
        XCTAssertEqual(row("Gibt es nicht", template: unresolvable).catalogIdentity(in: context), .catalog(slug: nil), "Katalog-Zeile ohne auffindbaren Eintrag")
        // Bugfix: eine ID, die auf KEINE existierende Vorlage mehr zeigt (z.B. von
        // deduplicateTemplatesIfNeeded geloescht), faellt jetzt auf denselben
        // alias-faehigen Namens-Lookup zurueck wie eine Zeile ganz ohne ID — vorher
        // pauschal `.custom`, was die Zeile bei equipmentlosem `.custom` bei jedem
        // Orts-/Equipment-Wechsel archivierte statt sie zu ersetzen.
        XCTAssertEqual(row("Bench Press", templateID: UUID()).catalogIdentity(in: context), .catalog(slug: "benchpress"), "Vorlage geloescht: Name identifiziert den Katalogeintrag trotzdem eindeutig")
    }

    /// Bekannter, akzeptierter Seiteneffekt dieses Fixes: eine Zeile, deren eigene
    /// Custom-Vorlage geloescht wurde, faellt — genau wie eine Zeile mit toter
    /// Katalog-ID — auf den Namens-Lookup zurueck. Trifft der (eingefrorene)
    /// Namens-Snapshot zufaellig einen Katalognamen, wird sie fortan als
    /// Katalog-Eintrag behandelt statt weiter als eigene Uebung. Dieser Fall ist
    /// selten (Custom-Vorlage geloescht UND Namenskollision mit dem Katalog) und
    /// wiegt klar leichter als der behobene Bug (jede Zeile mit toter ID wurde
    /// unabhaengig vom Equipment-Bedarf archiviert statt ersetzt) — solange die
    /// eigene Vorlage noch existiert, bleibt die Zeile `.custom`
    /// (`testCustomRowWithACatalogNameStaysCustom`), nur eine bereits geloeschte
    /// Vorlage ist betroffen.
    func testExerciseWithDeletedCustomTemplateFallsBackToCatalogNameMatch() throws {
        let deletedCustomID = UUID()
        let row = Exercise(name: "Bench Press", exerciseTemplateID: deletedCustomID, equipment: .barbell)
        context.insert(row)

        XCTAssertEqual(row.catalogIdentity(in: context), .catalog(slug: "benchpress"),
                       "ohne erreichbare eigene Vorlage entscheidet bewusst der Name — Namenskollisionen bei geloeschten Customs sind der bekannte Seiteneffekt dieses Fixes")
    }
}
#endif
