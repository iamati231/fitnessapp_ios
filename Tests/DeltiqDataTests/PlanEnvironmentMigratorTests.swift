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
<<<<<<< HEAD
=======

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
        XCTAssertEqual(row("Bench Press", templateID: UUID()).catalogIdentity(in: context), .custom, "Vorlage geloescht: defensiv eigene Uebung")
    }
>>>>>>> d5aad92ed4c634cd2c833c7743eaa190963192cf
}
#endif
