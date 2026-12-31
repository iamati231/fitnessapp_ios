#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore
import ZIPFoundation

/// DEL-199: End-to-End-Roundtrip für die Datenportabilität —
/// Seed → Export (ZIP) → Import in einen FRISCHEN Container → Assert.
///
/// Genau dieser Pfad ist im Mai 2026 real schiefgegangen (DEL-182-188:
/// Wipe vor Validation + Grapheme-Cluster-Parser-Bug = kompletter
/// Datenbestand weg). Die Unit-Tests in `CSVRoundtripTests` decken die
/// Parser-Schicht ab; HIER wird die volle Pipeline durch ZIPFoundation,
/// alle CSV-Builder und den Three-Pass-Merge verifiziert.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DataPortabilityRoundtripTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    /// Befüllt einen Context mit einem realistischen Mini-Datenbestand:
    /// Profil, Plan→Day→Exercise-Kette, Session mit Logs, PR, Gear,
    /// Messung, Wasser — plus ein Orphan-Log (Session-Backref nil), wie
    /// es das DEL-051-Snapshot-Pattern erlaubt.
    private func seed(_ context: ModelContext) throws {
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172,
            profile: .male,
            goalWeightKg: 74,
            environment: .gym
        )
        profile.firstName = "Test"
        context.insert(profile)

        let plan = TrainingPlan(name: "Roundtrip-Plan", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Push", weekday: 2, type: .push, plan: plan)
        context.insert(day)
        // DEL-208: Übung MITTEN in einer Deload-Woche (DEL-200) — das
        // suggestedWeight ist halbiert, das Original liegt im Snapshot.
        // Der Import muss aufs Original normalisieren.
        let exercise = Exercise(name: "Bench Press", sets: 3, suggestedWeight: 40, day: day)
        exercise.deloadOriginalWeight = 80
        context.insert(exercise)

        let gear = Gear(name: "Testschuh", type: .shoe)
        context.insert(gear)

        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_750_000_000),
            endTime: Date(timeIntervalSince1970: 1_750_003_600),
            durationMinutes: 60, exerciseCount: 1, totalSets: 2,
            totalVolumeKg: 1_280, isCompleted: true, day: day
        )
        session.gear = gear
        context.insert(session)

        for setIndex in 0..<2 {
            let log = ExerciseLog(
                date: session.startTime, setIndex: setIndex,
                weight: 80, reps: 8, rir: 2,
                exercise: exercise, session: session
            )
            context.insert(log)
        }
        // Orphan-Log: nur Snapshot-Identität, keine Session (DEL-189-Pfad).
        let orphan = ExerciseLog(
            date: Date(timeIntervalSince1970: 1_749_000_000),
            setIndex: 0, weight: 60, reps: 10, rir: 3
        )
        orphan.exerciseNameSnapshot = "Back Squat"
        context.insert(orphan)

        context.insert(PersonalRecordEntry(
            date: session.startTime, exerciseName: "Bench Press",
            kindRaw: "estimated1RM", value: 100, previousValue: 95,
            weightKg: 80, reps: 8, session: session
        ))
        context.insert(BodyMeasurement(
            date: Date(timeIntervalSince1970: 1_749_500_000),
            ageYearsAtMeasurement: 32, weightKg: 78.5
        ))
        context.insert(WaterEntry(
            date: Date(timeIntervalSince1970: 1_750_000_000), amountMl: 500
        ))
        try context.save()
    }

    // MARK: - Tests

    func testExportImportRoundtripRestoresAllRows() async throws {
        // 1) Quelle befüllen + exportieren.
        let source = try makeContainer()
        try seed(source.mainContext)
        let bundle = try DataExportService.makeExport(context: source.mainContext)
        XCTAssertGreaterThan(bundle.data.count, 500, "ZIP darf nicht leer sein")

        // 2) In einen FRISCHEN Container importieren (Append auf leer =
        //    Neues-Gerät-Szenario).
        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        // 3) Asserts — Result-Counter UND echte Store-Inhalte.
        XCTAssertEqual(result.errorRows, 0, "Roundtrip darf keine Row-Errors produzieren")
        let ctx = target.mainContext
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<UserBodyProfile>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<TrainingPlan>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<TrainingDay>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<Exercise>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseLog>()), 3,
                       "2 Session-Logs + 1 Orphan-Log")
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PersonalRecordEntry>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<Gear>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<BodyMeasurement>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WaterEntry>()), 1)

        // 4) Beziehungen + Werte stichprobenartig.
        let plan = try ctx.fetch(FetchDescriptor<TrainingPlan>()).first
        XCTAssertEqual(plan?.isActive, true, "DEL-192: aktiver Plan bleibt aktiv")
        let importedExercise = plan?.days.first?.exercises.first
        XCTAssertEqual(importedExercise?.name, "Bench Press")
        // DEL-208: Mid-Deload-Export wird beim Import aufs Original
        // normalisiert — NICHT die halbierten 40 kg übernehmen.
        XCTAssertEqual(importedExercise?.suggestedWeight, 80,
                       "Deload-Original muss restauriert werden, nicht das halbierte Gewicht")
        XCTAssertNil(importedExercise?.deloadOriginalWeight,
                     "Import landet im sauberen Nicht-Deload-Zustand")
        XCTAssertNotNil(importedExercise?.deloadRestoredAt,
                        "das Zurueckstellen beim Import ist ein Deload-Ende: die Deload-Saetze duerfen nicht vorbelegen")
        let profile = try ctx.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(profile?.firstName, "Test")
        let session = try ctx.fetch(FetchDescriptor<WorkoutSession>()).first
        XCTAssertEqual(session?.logs.count, 2)
        XCTAssertNotNil(session?.gear, "Gear-FK muss über die idMap resolven")
    }

    func testDeloadRestoreDateSurvivesRoundtrip() async throws {
        let restoredAt = Date(timeIntervalSince1970: 1_750_100_000)
        let source = try makeContainer()
        try seed(source.mainContext)
        let seeded = try source.mainContext.fetch(FetchDescriptor<Exercise>())
        let exercise = try XCTUnwrap(seeded.first)
        exercise.deloadOriginalWeight = nil
        exercise.deloadRestoredAt = restoredAt
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly)

        let imported = try target.mainContext.fetch(FetchDescriptor<Exercise>())
        XCTAssertEqual(imported.first?.deloadRestoredAt, restoredAt)
    }

    /// Review DA-06 und DA-12: beides ging bisher beim Wiederherstellen verloren.
    func testHiddenByLocationFlagAndAmrapStationSurviveRoundtrip() async throws {
        let source = try makeContainer()
        try seed(source.mainContext)
        let exercise = try XCTUnwrap(source.mainContext.fetch(FetchDescriptor<Exercise>()).first)
        exercise.isArchived = true
        exercise.archivedByEnvironmentChange = true
        let session = try XCTUnwrap(source.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        session.partialReps = 4
        session.partialRepsExerciseName = "Bench Press"
        session.partialRepsExerciseIndex = 2
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .replace)

        let restored = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<Exercise>()).first)
        XCTAssertTrue(restored.archivedByEnvironmentChange)
        let restoredSession = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(restoredSession.partialRepsExerciseIndex, 2)
    }

    func testReimportIntoSameStoreSkipsDuplicates() async throws {
        // Append-Import in den GLEICHEN Store: alles Duplikat, nichts doppelt.
        let container = try makeContainer()
        try seed(container.mainContext)
        let bundle = try DataExportService.makeExport(context: container.mainContext)

        let result = try await DataImportService.performImport(
            zipData: bundle.data,
            context: container.mainContext,
            strategy: .appendOnly
        )

        let ctx = container.mainContext
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WorkoutSession>()), 1,
                       "Session darf nicht dupliziert werden")
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseLog>()), 3)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<UserBodyProfile>()), 1,
                       "Profil bleibt Singleton (DEL-191: in-place update)")
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PersonalRecordEntry>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<Gear>()), 1)
        XCTAssertGreaterThan(result.totalSkipped, 0)
        // Pläne sind bewusst append-immer (User darf Duplikate haben) —
        // deshalb hier KEIN Plan-Count-Assert.
    }

    /// Review PR 427: ein in lbs getippter Wert liegt genauer im Bestand als im Export (155 lbs = 70.30676 kg) und
    /// darf beim Anhaengen der eigenen Sicherung nicht doppelt entstehen.
    func testReimportingAPoundWeightAddsNoSecondMeasurement() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seed(context)
        let measurement = try XCTUnwrap(context.fetch(FetchDescriptor<BodyMeasurement>()).first)
        measurement.weightKg = WeightUnit.lbs.toKg(155)
        try context.save()
        let bundle = try DataExportService.makeExport(context: context)

        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: context, strategy: .appendOnly)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BodyMeasurement>()), 1)
    }

    /// Review PR 428: zwei Geraete haben dasselbe Produkt importiert, eines mit korrigierten Werten. Beim Anhaengen
    /// bleibt der Strichcode nur am vorhandenen Eintrag, sonst trifft ein erneuter Scan mal den einen, mal den anderen.
    func testAppendingABackupLeavesTheBarcodeOnTheExistingFood() async throws {
        func quark(protein: Double) -> FoodCatalogEntry {
            let entry = FoodCatalogEntry(
                displayName: "Quark", source: .onlineImported, category: .other,
                kcalPer100g: 67, proteinPer100g: protein, carbsPer100g: 4, fatPer100g: 0.2
            )
            entry.productCode = "4000000000001"
            return entry
        }
        let source = try makeContainer()
        source.mainContext.insert(quark(protein: 10))
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)
        let target = try makeContainer()
        let local = quark(protein: 12)
        target.mainContext.insert(local)
        try target.mainContext.save()

        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly)

        let entries = try target.mainContext.fetch(FetchDescriptor<FoodCatalogEntry>())
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.filter { $0.productCode == "4000000000001" }.map(\.catalogID), [local.catalogID])
    }

    func testReplaceImportWipesBeforeRestore() async throws {
        // Replace: Store enthält EXTRA-Daten, die nicht im ZIP sind — nach
        // dem Replace-Import müssen sie weg sein.
        let container = try makeContainer()
        try seed(container.mainContext)
        let bundle = try DataExportService.makeExport(context: container.mainContext)

        // Extra-Session NACH dem Export anlegen (simuliert "neue Daten,
        // die das Backup nicht kennt").
        let extra = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_751_000_000),
            endTime: Date(timeIntervalSince1970: 1_751_003_600),
            durationMinutes: 45, isCompleted: true
        )
        container.mainContext.insert(extra)
        try container.mainContext.save()
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 2)

        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: container.mainContext,
            strategy: .replace
        )
        XCTAssertEqual(
            try container.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 1,
            "Replace muss die Extra-Session entfernen und exakt den ZIP-Stand herstellen"
        )
    }

    func testGarbageZipThrowsWithoutWiping() async throws {
        // DEL-183-Regression: ein kaputtes ZIP darf bei Replace NIEMALS
        // erst wipen und dann scheitern.
        let container = try makeContainer()
        try seed(container.mainContext)
        let garbage = Data("definitiv kein zip".utf8)

        // `performImport` ist jetzt `async` — `XCTAssertThrowsError`s
        // Autoclosure-Parameter ist das nicht, deshalb manuelles do/catch
        // statt der sonst ueblichen Einzeiler-Assertion.
        do {
            _ = try await DataImportService.performImport(
                zipData: garbage,
                context: container.mainContext,
                strategy: .replace
            )
            XCTFail("Erwartete einen Fehler fuer ein ungueltiges ZIP")
        } catch {
            // erwartet
        }
        XCTAssertEqual(
            try container.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 1,
            "Bestand muss nach abgelehntem ZIP unangetastet sein — Validate-first!"
        )
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<UserBodyProfile>()), 1)
    }

    /// Audit-Fund (Modul Export/Import/Backup): `importWorkouts`/`importPRs`/
    /// `importMealItems` behandelten eine unaufloesbare `day_id`/`session_id`/
    /// `meal_id`-Referenz STILL (kein RowError), waehrend `importPlanExercises`/
    /// `importLogs` fuer dieselbe Art FK bereits eine Hinweiszeile in errors.csv
    /// schreiben — inkonsistent. Fix: alle drei schreiben jetzt denselben
    /// "not found — importing as orphan"-Hinweis, OHNE den Import der Zeile
    /// selbst abzulehnen (Orphan-Toleranz bleibt, nur sichtbar statt still).
    func testOrphanDayIDInWorkoutsCSVIsLoggedNotSilent() async throws {
        let source = try makeContainer()
        let plan = TrainingPlan(name: "Orphan-Test-Plan", programType: "custom", isActive: true)
        source.mainContext.insert(plan)
        let day = TrainingDay(name: "Push", weekday: 2, type: .push, plan: plan)
        source.mainContext.insert(day)
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_750_000_000),
            endTime: Date(timeIntervalSince1970: 1_750_003_600),
            durationMinutes: 60, isCompleted: true, day: day
        )
        source.mainContext.insert(session)
        try source.mainContext.save()

        let bundle = try DataExportService.makeExport(context: source.mainContext)

        // ZIP entpacken, die in workouts.csv exportierte day_id durch eine
        // garantiert unbekannte ersetzen (simuliert ein Teil-Backup, dessen
        // plan_days.csv diesen Tag nicht mehr enthaelt).
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("orphan-day-id-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let zipURL = tmpDir.appendingPathComponent("export.zip")
        try bundle.data.write(to: zipURL)
        let extractedDir = tmpDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractedDir, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: zipURL, to: extractedDir)

        let workoutsURL = extractedDir.appendingPathComponent("workouts.csv")
        let workoutsText = try String(contentsOf: workoutsURL, encoding: .utf8)
        let realDayID = try CSVReader(workoutsText).rows().first?["day_id"] ?? ""
        XCTAssertFalse(realDayID.isEmpty, "Export muss eine echte day_id enthalten")
        let corrupted = workoutsText.replacingOccurrences(of: realDayID, with: "00000000-0000-0000-0000-000000000000")
        try corrupted.write(to: workoutsURL, atomically: true, encoding: .utf8)

        try FileManager.default.removeItem(at: zipURL)
        try FileManager.default.zipItem(at: extractedDir, to: zipURL, shouldKeepParent: false)
        let modifiedZipData = try Data(contentsOf: zipURL)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: modifiedZipData,
            context: target.mainContext,
            strategy: .appendOnly
        )

        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 1,
                       "Orphan-Import bleibt erlaubt — die Session wird trotzdem angelegt")
        XCTAssertGreaterThan(result.errorRows, 0, "Unbekannte day_id muss jetzt als Fehlerzeile sichtbar sein")
        let errorsText = result.errorsCSV.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(errorsText.contains("day_id"), "errors.csv muss den day_id-Hinweis enthalten")
        XCTAssertTrue(errorsText.contains("not found"), "errors.csv muss den Orphan-Hinweis enthalten")
    }

    /// Modul-6-Audit: der Non-Empty-Check in `extractAndValidate` prüfte
    /// bisher nur die Byte-Länge dreier fest gewählter "Anker"-CSVs (`> 50`)
    /// statt einer echten Zeilenzahl — allein die Kopfzeile von `profile.csv`
    /// (41 Spalten) überschreitet das schon ohne eine einzige Datenzeile.
    /// Ein Export aus einem komplett leeren Context (kein Profil, kein Plan,
    /// kein Workout, keine Mahlzeiten, kein Custom-Exercise, ...) erzeugt
    /// genau das: jede CSV-Datei im ZIP enthält nur ihre Kopfzeile — das darf
    /// nicht als "brauchbares Backup" gelten.
    func testImportRejectsAZipWhereEveryCSVFileIsHeaderOnly() async throws {
        let emptySource = try makeContainer()
        let bundle = try DataExportService.makeExport(context: emptySource.mainContext)

        let target = try makeContainer()
        do {
            _ = try await DataImportService.performImport(
                zipData: bundle.data,
                context: target.mainContext,
                strategy: .appendOnly
            )
            XCTFail("ein Backup ohne eine einzige Datenzeile in irgendeiner CSV-Datei darf nicht als brauchbar gelten")
        } catch {
            // erwartet
        }
    }

    /// Gegenprobe zum obigen Test: ein Backup OHNE Profil/Plan/Workout, aber
    /// MIT echten Daten in einer anderen Kategorie (hier: Mahlzeiten), ist
    /// sehr wohl brauchbar und darf nicht abgelehnt werden. Eine erste
    /// Fassung des Non-Empty-Checks verlangte Daten konkret in
    /// profile.csv/workouts.csv/plans.csv und brach dadurch genau dieses
    /// (bereits bestehende und ganz legitime) Szenario — siehe
    /// `testMealsAndItemsSurviveExportImportRoundtrip` weiter unten, das
    /// exakt so einen Context exportiert.
    func testImportAcceptsAZipWithRealDataOnlyInNonAnchorFiles() async throws {
        let source = try makeContainer()
        let meal = MealEntry(date: Date(timeIntervalSince1970: 1_750_100_000), mealType: .lunch)
        source.mainContext.insert(meal)
        source.mainContext.insert(MealItem(
            catalogID: "chicken_breast", nameSnapshot: "Haehnchenbrust", quantity: 150, unit: .gram,
            nutrients: NutrientValues(kcal: 248, proteinG: 46.5, carbsG: 0, fatG: 5.4), meal: meal
        ))
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )
        XCTAssertEqual(result.errorRows, 0)
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<MealEntry>()), 1,
                       "ein Backup ohne Profil/Plan/Workout, aber mit echten Mahlzeiten, muss importierbar bleiben")
    }

    // MARK: - DEL-225

    /// Zwei Serien DERSELBEN Uebung in EINER Session — schwerer Hauptsatz
    /// frueh, Back-off-Saetze spaeter. Nichts in der App verhindert das, und
    /// beide Serien beginnen bei set_index 0.
    ///
    /// Vor DEL-225 bestand der Dedup-Schluessel aus (session.startTime,
    /// set_index, name_snapshot) — fuer beide Serien identisch. Die komplette
    /// zweite Serie wurde beim Import still als Duplikat verworfen.
    func testSecondSeriesOfSameExerciseSurvivesImport() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Zwei-Serien", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Push", weekday: 2, type: .push, plan: plan)
        ctx.insert(day)
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_000_000),
            endTime: Date(timeIntervalSince1970: 1_760_005_400),
            durationMinutes: 90, isCompleted: true, day: day
        )
        ctx.insert(session)

        // Zwei separate Exercise-Rows mit demselben Namen — genau so entsteht
        // der Fall im Tages-Editor bzw. im aktiven Workout.
        for (offset, weight) in [(0, 100.0), (2_400, 70.0)] {
            let exercise = Exercise(name: "Bench Press", sets: 3, day: day)
            ctx.insert(exercise)
            for setIndex in 0..<3 {
                let log = ExerciseLog(
                    date: session.startTime.addingTimeInterval(Double(offset + setIndex * 120)),
                    setIndex: setIndex,
                    weight: weight, reps: weight == 100 ? 5 : 12, rir: 2,
                    exercise: exercise, session: session
                )
                log.exerciseNameSnapshot = "Bench Press"
                ctx.insert(log)
            }
        }
        try ctx.save()
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseLog>()), 6)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<ExerciseLog>()), 6,
            "beide Serien muessen ankommen — vorher wurden 3 Saetze still verworfen"
        )
    }

    /// Derselbe Import zweimal darf nichts verdoppeln. Das ist die Invariante,
    /// die der neue Dedup-Schluessel (mit Log-Zeitstempel) halten muss —
    /// ein Schluessel ueber die Uebungs-Identitaet haette hier verdoppelt,
    /// weil `importPlanExercises` kein Dedup hat und beim zweiten Lauf neue
    /// Exercise-Rows anlegt.
    func testDoubleImportDoesNotDuplicateLogs() async throws {
        let source = try makeContainer()
        try seed(source.mainContext)
        let bundle = try DataExportService.makeExport(context: source.mainContext)
        let logCount = try source.mainContext.fetchCount(FetchDescriptor<ExerciseLog>())

        let target = try makeContainer()
        for _ in 0..<2 {
            _ = try await DataImportService.performImport(
                zipData: bundle.data,
                context: target.mainContext,
                strategy: .appendOnly
            )
        }

        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<ExerciseLog>()), logCount,
            "zweiter Import derselben ZIP darf keine Logs verdoppeln"
        )
    }

    /// Ein ergaenzender Import darf den LAUFENDEN Plan des Users nicht
    /// umschalten. Vorher deaktivierte jedes Backup mit aktivem Plan
    /// bedingungslos alle bestehenden aktiven Plaene.
    func testAppendImportDoesNotHijackActivePlan() async throws {
        let source = try makeContainer()
        try seed(source.mainContext)   // enthaelt einen aktiven "Roundtrip-Plan"
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        // Ziel hat schon einen eigenen aktiven Plan.
        let target = try makeContainer()
        let mine = TrainingPlan(name: "Mein laufender Plan", programType: "custom", isActive: true)
        target.mainContext.insert(mine)
        try target.mainContext.save()

        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        XCTAssertTrue(mine.isActive, "der eigene Plan muss aktiv bleiben")
        let active = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>())
            .filter(\.isActive)
        XCTAssertEqual(active.count, 1, "es darf genau EIN aktiver Plan existieren")
        XCTAssertEqual(active.first?.name, "Mein laufender Plan")
    }

    /// Die Swap-Referenz (DEL-091 Urlaubs-Modus) muss den Roundtrip
    /// ueberleben — sonst ist der Tausch nach einem Restore nicht mehr
    /// zuruecknehmbar.
    func testSwappedFromOriginalSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let plan = TrainingPlan(name: "Swap-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Push", weekday: 2, type: .push, plan: plan)
        ctx.insert(day)
        let original = Exercise(name: "Bench Press", sets: 3, day: day)
        ctx.insert(original)
        let replacement = Exercise(name: "Push-Up", sets: 3, day: day)
        replacement.swappedFromOriginal = original
        ctx.insert(replacement)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<Exercise>())
        let swapped = imported.first { $0.name == "Push-Up" }
        XCTAssertNotNil(swapped?.swappedFromOriginal, "Swap-Referenz fehlt nach dem Import")
        XCTAssertEqual(swapped?.swappedFromOriginal?.name, "Bench Press")
    }

    // MARK: - Bugfix (Audit): Zeitformat + Generator-Metadaten im Roundtrip

    /// Vor diesem Fix hatten `buildDays`/`buildWorkouts`/`buildPlans` keine
    /// Spalten fuer `timeFormat`/`timeCapMinutes` (Tag), die sieben
    /// Zeitformat-Ergebnisfelder (Session) oder `generatorInputRaw` (Plan) -
    /// jeder Export/Import-Roundtrip (Backups eingeschlossen) verwandelte
    /// einen AMRAP-Tag stillschweigend in einen normalen Satz/Wiederholungs-
    /// Tag, loeschte das WOD-Ergebnis komplett und deaktivierte "neu rechnen"
    /// fuer Wizard-generierte Plaene fuer immer.
    ///
    /// Bugfix (Audit, Nachtrag): dieser Test behauptete "Generator-Metadaten"
    /// im Namen/Kommentar abzudecken, pruefte aber nur `generatorInputRaw`
    /// (Plan-Ebene) - `TrainingDay.generationFingerprint`/
    /// `.generatorSequenceIndex` fehlten in `buildDays`/`importPlanDays`
    /// KOMPLETT und wurden von keinem Test erfasst. Genau die Luecke, vor
    /// der der urspruengliche Fix eigentlich schuetzen sollte: nach jedem
    /// Restore ueberspringt `PlanGeneratorInstantiator.recalculate` (siehe
    /// dort: `guard let sequenceIndex = day.generatorSequenceIndex ... else
    /// { continue }`) jeden Tag des Plans, "neu rechnen" tut fortan nichts
    /// mehr - ohne Fehler, ohne Hinweis.
    func testTimedFormatDayAndSessionSurviveRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "WOD-Plan", programType: "custom", isActive: true)
        plan.generatorInputRaw = #"{"selections":[]}"#
        ctx.insert(plan)
        let day = TrainingDay(
            name: "Cindy", weekday: 2, type: .fullBody, plan: plan,
            timeFormat: .amrap, timeCapMinutes: 20,
            generationFingerprint: "fingerprint-cindy-v1",
            generatorSequenceIndex: 1
        )
        ctx.insert(day)
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_100_000),
            endTime: Date(timeIntervalSince1970: 1_760_101_200),
            durationMinutes: 20, isCompleted: true, dayName: "Cindy", day: day,
            timeFormatSnapshot: .amrap,
            roundsCompleted: 15,
            partialReps: 7,
            partialRepsExerciseName: "Kniebeugen",
            completedTarget: true
        )
        ctx.insert(session)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let importedDay = try target.mainContext.fetch(FetchDescriptor<TrainingDay>()).first
        XCTAssertEqual(importedDay?.timeFormat, .amrap, "Zeitformat-Tag darf nach dem Roundtrip nicht zu einem normalen Tag werden")
        XCTAssertEqual(importedDay?.timeCapMinutes, 20)
        XCTAssertEqual(importedDay?.generationFingerprint, "fingerprint-cindy-v1",
                       "ohne Fingerprint erkennt \"neu rechnen\" den Tag faelschlich als unveraendert/veraendert")
        XCTAssertEqual(importedDay?.generatorSequenceIndex, 1,
                       "ohne sequenceIndex ueberspringt recalculate() den Tag fuer immer - \"neu rechnen\" wuerde stillschweigend nichts mehr tun")

        let importedSession = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        XCTAssertEqual(importedSession?.timeFormatSnapshot, .amrap)
        XCTAssertEqual(importedSession?.roundsCompleted, 15)
        XCTAssertEqual(importedSession?.partialReps, 7)
        XCTAssertEqual(importedSession?.partialRepsExerciseName, "Kniebeugen")
        XCTAssertEqual(importedSession?.completedTarget, true)

        let importedPlan = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        XCTAssertEqual(importedPlan?.generatorInputRaw, #"{"selections":[]}"#,
                       "\"neu rechnen\" braucht generatorInputRaw, um nach einem Restore weiter zu funktionieren")
    }

    /// `TrainingDay.isAutoFilledPlaceholder` muss den Export/Import-Roundtrip
    /// ueberleben - ohne die additive `is_auto_filled_placeholder`-Spalte in
    /// `buildDays`/`importPlanDays` wuerde ein exportierter und re-importierter
    /// Plan jeden echten Auto-Ruhetag stillschweigend auf `false` zuruecksetzen.
    /// Mix aus `true`/`false`, damit kein Test versehentlich beide Werte
    /// verwechselt (z.B. durch einen `?? true`-Tippfehler).
    func test_dataImportService_roundTrip_preservesIsAutoFilledPlaceholder() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Ganzkoerper-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let autoRestDay = TrainingDay(name: "Ruhetag", weekday: 3, type: .rest, plan: plan, isAutoFilledPlaceholder: true)
        ctx.insert(autoRestDay)
        let manualRestDay = TrainingDay(name: "Ruhetag", weekday: 5, type: .rest, plan: plan)
        ctx.insert(manualRestDay)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let importedDays = try target.mainContext.fetch(FetchDescriptor<TrainingDay>())
        let importedAutoRestDay = try XCTUnwrap(importedDays.first { $0.weekday == 3 })
        let importedManualRestDay = try XCTUnwrap(importedDays.first { $0.weekday == 5 })
        XCTAssertTrue(importedAutoRestDay.isAutoFilledPlaceholder)
        XCTAssertFalse(importedManualRestDay.isAutoFilledPlaceholder)
    }

    /// Nutzer-Feedback (13. August, zweite Runde): neues `.circuit`-Zeitformat
    /// - deckt sowohl die drei neuen `TrainingDay`-Felder (`circuitRounds`/
    /// `circuitRestSeconds`/`circuitMode`) als auch die drei neuen
    /// `WorkoutSession`-Resume-Felder ab (`circuitRoundsCompleted`,
    /// `circuitRestEndDate` als optionales Datum, `circuitCurrentRoundCheckedRaw`
    /// als Snapshot einer laufenden Pause mitten in einer Session) - gleiches
    /// Prinzip wie `testTimedFormatDayAndSessionSurviveRoundtrip` fuer AMRAP.
    func testCircuitDayAndSessionSurviveRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Zirkel-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(
            name: "Ganzkörper-Komplex", weekday: 2, type: .fullBody, plan: plan,
            timeFormat: .circuit,
            circuitRounds: 5, circuitRestSeconds: 90, circuitMode: .fixedReps
        )
        ctx.insert(day)
        let restEnd = Date(timeIntervalSince1970: 1_760_500_090)
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_500_000),
            endTime: Date(timeIntervalSince1970: 1_760_500_090),
            isCompleted: false, dayName: "Ganzkörper-Komplex", day: day,
            timeFormatSnapshot: .circuit,
            circuitRoundsCompleted: 2,
            circuitRestEndDate: restEnd,
            circuitCurrentRoundCheckedRaw: "0,2"
        )
        ctx.insert(session)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let importedDay = try target.mainContext.fetch(FetchDescriptor<TrainingDay>()).first
        XCTAssertEqual(importedDay?.timeFormat, .circuit)
        XCTAssertEqual(importedDay?.circuitRounds, 5)
        XCTAssertEqual(importedDay?.circuitRestSeconds, 90)
        XCTAssertEqual(importedDay?.circuitMode, .fixedReps)

        let importedSession = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        XCTAssertEqual(importedSession?.timeFormatSnapshot, .circuit)
        XCTAssertEqual(importedSession?.circuitRoundsCompleted, 2)
        XCTAssertEqual(
            importedSession?.circuitRestEndDate.map { $0.timeIntervalSince1970.rounded() },
            restEnd.timeIntervalSince1970.rounded(),
            "circuitRestEndDate muss den laufenden Pausen-Countdown ueberleben, sonst verliert ein Backup/Restore mitten in einer Pause die verbleibende Zeit"
        )
        XCTAssertEqual(importedSession?.circuitCurrentRoundCheckedRaw, "0,2")
    }

    /// Paket 2 (strukturierte Ausdauereinheiten): CSV-Export/-Import der
    /// sechs neuen `TrainingDay`-Konfigurationsfelder und der sieben neuen
    /// `WorkoutSession`-Ergebnisfelder, gleiches Prinzip wie
    /// `testCircuitDayAndSessionSurviveRoundtrip` fuer `.circuit` - bisher
    /// war dieser Pfad nur per Code-Review behauptet ("additiv ergaenzt"),
    /// nicht durch einen Test belegt (docs/DELTIQ_DEVICE_ACCEPTANCE.md,
    /// Paket-2-Abschlussnachtrag).
    func testEnduranceIntervalsDayAndSessionSurviveRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Lauf-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(
            name: "Intervals", weekday: 3, type: .fullBody, plan: plan,
            timeFormat: .enduranceIntervals,
            enduranceWarmupDurationSeconds: 600,
            enduranceCooldownDurationSeconds: 300,
            enduranceIntervalRounds: 5,
            enduranceWorkDurationSeconds: nil,
            enduranceWorkDistanceKm: 1.0,
            enduranceRestDurationSeconds: 120,
            enduranceSportKind: .cycling
        )
        ctx.insert(day)
        // Sportart-Unterscheidung gilt auch auf Exercise-Ebene (einfache
        // Ausdauereinheiten) - hier an einem Tag mit anderem Format
        // mitgeprueft, damit kein zweiter fast identischer Test noetig ist.
        let simpleRunDay = TrainingDay(name: "Easy Run", weekday: 5, type: .cardio, plan: plan)
        ctx.insert(simpleRunDay)
        let runExercise = Exercise(
            name: "Easy Run", sets: 1, repsMin: 1, repsMax: 1,
            isCardio: true, targetDurationMinutes: 30, day: simpleRunDay
        )
        runExercise.enduranceSportKind = .running
        ctx.insert(runExercise)
        let phaseEnd = Date(timeIntervalSince1970: 1_760_500_090)
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_500_000),
            endTime: Date(timeIntervalSince1970: 1_760_500_090),
            isCompleted: false, dayName: "Intervalle", day: day,
            timeFormatSnapshot: .enduranceIntervals,
            endurancePhase: .rest,
            enduranceCurrentRoundNumber: 2,
            enduranceRoundsCompleted: 1,
            endurancePhaseEndDate: phaseEnd,
            endurancePausedRemainingSeconds: 42,
            enduranceWarmupSkipped: true,
            enduranceCooldownSkipped: false
        )
        ctx.insert(session)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let importedDays = try target.mainContext.fetch(FetchDescriptor<TrainingDay>())
        let importedDay = importedDays.first { $0.timeFormat == .enduranceIntervals }
        XCTAssertEqual(importedDay?.enduranceSportKind, .cycling)
        let importedRunDay = importedDays.first { $0.name == "Easy Run" }
        XCTAssertEqual(importedRunDay?.exercises.first?.enduranceSportKind, .running)
        XCTAssertEqual(importedDay?.timeFormat, .enduranceIntervals)
        XCTAssertEqual(importedDay?.enduranceWarmupDurationSeconds, 600)
        XCTAssertEqual(importedDay?.enduranceCooldownDurationSeconds, 300)
        XCTAssertEqual(importedDay?.enduranceIntervalRounds, 5)
        XCTAssertNil(importedDay?.enduranceWorkDurationSeconds)
        XCTAssertEqual(importedDay?.enduranceWorkDistanceKm, 1.0)
        XCTAssertEqual(importedDay?.enduranceRestDurationSeconds, 120)

        let importedSession = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        XCTAssertEqual(importedSession?.timeFormatSnapshot, .enduranceIntervals)
        XCTAssertEqual(importedSession?.endurancePhase, .rest)
        XCTAssertEqual(importedSession?.enduranceCurrentRoundNumber, 2)
        XCTAssertEqual(importedSession?.enduranceRoundsCompleted, 1, "uebersprungene Runde darf den Ergebnis-Zaehler nicht erreicht haben")
        XCTAssertEqual(
            importedSession?.endurancePhaseEndDate.map { $0.timeIntervalSince1970.rounded() },
            phaseEnd.timeIntervalSince1970.rounded()
        )
        XCTAssertEqual(importedSession?.endurancePausedRemainingSeconds, 42, "eine laufende Pause muss ein Backup/Restore ueberleben")
        XCTAssertTrue(importedSession?.enduranceWarmupSkipped ?? false)
        XCTAssertFalse(importedSession?.enduranceCooldownSkipped ?? true)
    }

    /// Altbestand/Legacy-Fall: ein Tag mit einem Namen, der eine Sportart
    /// nahelegt ("Radfahren"), aber ohne gesetztes `enduranceSportKind` -
    /// muss nach dem Roundtrip weiterhin `nil` sein. Beweist, dass die
    /// additive CSV-Spalte bei Fehlen NIE aus dem Tagnamen zurueckgeraten
    /// wird (siehe `TrainingDay.enduranceSportKind`-Doku).
    func testEnduranceSportKindDefaultsToNilOnRoundtripAndIsNotDerivedFromDayName() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Altbestand-Plan", programType: "custom", isActive: false)
        ctx.insert(plan)
        let day = TrainingDay(name: "Radfahren", weekday: 5, type: .cardio, plan: plan)
        ctx.insert(day)
        let exercise = Exercise(
            name: "Radfahren", sets: 1, repsMin: 1, repsMax: 1,
            isCardio: true, targetDurationMinutes: 45, day: day
        )
        ctx.insert(exercise)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingDay>()).first
        XCTAssertNil(imported?.enduranceSportKind)
        XCTAssertNil(imported?.exercises.first?.enduranceSportKind)
    }

    /// P8 Stufe-2, Paket D: der eingefrorene Tagesinhalts-Snapshot
    /// (`contentSnapshotJSON`/`contentSnapshotCapturedAt`) ist additiv und
    /// muss exakt die drei "gültigen" Fälle unterscheidbar überleben — nie
    /// erfasst (`nil`), gültig leer, gültig gefüllt. Die beiden kaputten
    /// Fälle (beschädigt / nicht unterstützte Version) deckt
    /// `testCorruptedContentSnapshotPayloadSurvivesRoundtripVerbatim` /
    /// `testUnsupportedSchemaVersionPayloadSurvivesRoundtripVerbatim` unten ab.
    func testContentSnapshotSurvivesRoundtripNeverCapturedValidEmptyValidFilled() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Snapshot-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .push, plan: plan)
        ctx.insert(day)

        // Fall 1: nie erfasst.
        let neverCaptured = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_761_000_000),
            endTime: Date(timeIntervalSince1970: 1_761_003_600),
            durationMinutes: 60, isCompleted: true, day: day
        )
        ctx.insert(neverCaptured)

        // Fall 2: gültig, aber leer (z.B. Ad-hoc-Session ohne je eine
        // Übung hinzuzufügen).
        let emptySnapshot = TrainingDayContentSnapshot(
            dayNameSnapshot: "Spontanes Training", dayCustomNameSnapshot: nil,
            dayLocalizationKeySnapshot: nil, weekday: 2, dayType: .custom,
            timeFormat: nil, timeCapMinutes: nil, circuitRounds: nil,
            circuitRestSeconds: nil, circuitMode: nil, exercises: []
        )
        let validEmpty = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_761_100_000),
            endTime: Date(timeIntervalSince1970: 1_761_101_800),
            durationMinutes: 30, isCompleted: true, isAdHoc: true, day: day
        )
        validEmpty.contentSnapshotJSON = emptySnapshot.encodedJSON()
        validEmpty.contentSnapshotCapturedAt = Date(timeIntervalSince1970: 1_761_100_000)
        ctx.insert(validEmpty)

        // Fall 3: gültig und gefüllt.
        let filledSnapshot = TrainingDayContentSnapshot(
            dayNameSnapshot: "Push A", dayCustomNameSnapshot: nil,
            dayLocalizationKeySnapshot: nil, weekday: 2, dayType: .push,
            timeFormat: nil, timeCapMinutes: nil, circuitRounds: nil,
            circuitRestSeconds: nil, circuitMode: nil,
            exercises: [
                TrainingDayContentSnapshot.ExerciseEntry(
                    orderIndex: 0, instanceID: UUID(), exerciseTemplateID: UUID(), nameSnapshot: "Bench Press",
                    customNameSnapshot: nil, role: .workingSet, supersetId: nil,
                    isCardio: false, isTimeBased: false, cardioEquipment: .none,
                    sets: 3, repsMin: 6, repsMax: 10, restSeconds: 120,
                    targetRir: 2, targetDistanceKm: nil, targetDurationMinutes: nil
                )
            ]
        )
        let validFilled = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_761_200_000),
            endTime: Date(timeIntervalSince1970: 1_761_203_600),
            durationMinutes: 60, isCompleted: true, day: day
        )
        validFilled.contentSnapshotJSON = filledSnapshot.encodedJSON()
        validFilled.contentSnapshotCapturedAt = Date(timeIntervalSince1970: 1_761_200_000)
        ctx.insert(validFilled)

        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(
            FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startTime)])
        )
        XCTAssertEqual(imported.count, 3)

        XCTAssertEqual(imported[0].contentSnapshotState, .notCaptured, "Fall 1 (nie erfasst) darf nicht rückwirkend aufgefüllt werden")
        XCTAssertNil(imported[0].contentSnapshotCapturedAt)

        guard case .available(let restoredEmpty) = imported[1].contentSnapshotState else {
            return XCTFail("Fall 2 (gültig leer) muss nach dem Roundtrip lesbar bleiben")
        }
        XCTAssertTrue(restoredEmpty.exercises.isEmpty, "eine leere Übungsliste ist gültig, kein Fehler")
        XCTAssertNotNil(imported[1].contentSnapshotCapturedAt)

        guard case .available(let restoredFilled) = imported[2].contentSnapshotState else {
            return XCTFail("Fall 3 (gültig gefüllt) muss nach dem Roundtrip lesbar bleiben")
        }
        XCTAssertEqual(restoredFilled, filledSnapshot, "Payload muss exakt wiederhergestellt werden, nicht nur teilweise")
    }

    /// Eine beschädigte Payload (z.B. durch Store-Korruption VOR dem Export
    /// entstanden) wird vom Export/Import 1:1 durchgereicht — niemals
    /// stillschweigend gelöscht, repariert oder durch den (beim Import ggf.
    /// ganz anderen) Live-Tag ersetzt. Erst der LESEZUGRIFF entscheidet
    /// "unreadable", nie der Import selbst.
    func testCorruptedContentSnapshotPayloadSurvivesRoundtripVerbatim() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let plan = TrainingPlan(name: "Snapshot-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .push, plan: plan)
        ctx.insert(day)
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_761_300_000),
            endTime: Date(timeIntervalSince1970: 1_761_303_600),
            durationMinutes: 60, isCompleted: true, day: day
        )
        session.contentSnapshotJSON = "{ kaputt, das ist kein JSON"
        session.contentSnapshotCapturedAt = Date(timeIntervalSince1970: 1_761_300_000)
        ctx.insert(session)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        guard case .unreadable(.corrupted) = imported?.contentSnapshotState else {
            return XCTFail("beschädigtes JSON muss nach dem Roundtrip weiterhin als .unreadable(.corrupted) erkennbar sein, nicht verschwinden oder lesbar werden: \(String(describing: imported?.contentSnapshotState))")
        }
    }

    /// Eine Payload mit einer (aus Sicht DIESER App-Version) zukünftigen,
    /// nicht unterstützten `schemaVersion` darf beim Import nicht einfach
    /// verworfen oder als "nie erfasst" behandelt werden — ein künftiges
    /// Feld-Redesign muss ein ALTES Backup unverändert transportieren
    /// können, bis eine App-Version kommt, die die neue Version versteht.
    func testUnsupportedSchemaVersionPayloadSurvivesRoundtripVerbatim() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let plan = TrainingPlan(name: "Snapshot-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .push, plan: plan)
        ctx.insert(day)
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_761_400_000),
            endTime: Date(timeIntervalSince1970: 1_761_403_600),
            durationMinutes: 60, isCompleted: true, day: day
        )
        // Handgeschriebenes JSON mit einer absichtlich zukünftigen Version -
        // die echten Feldnamen sind irrelevant, nur `schemaVersion` zählt.
        session.contentSnapshotJSON = #"{"schemaVersion":999,"dayNameSnapshot":"x","weekday":2,"dayType":"push","exercises":[]}"#
        session.contentSnapshotCapturedAt = Date(timeIntervalSince1970: 1_761_400_000)
        ctx.insert(session)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        guard case .unreadable(.unsupportedSchemaVersion(999)) = imported?.contentSnapshotState else {
            return XCTFail("eine zukünftige schemaVersion muss nach dem Roundtrip exakt als .unreadable(.unsupportedSchemaVersion(999)) erkennbar bleiben: \(String(describing: imported?.contentSnapshotState))")
        }
    }

    /// HealthKit-Import: `importSourceName`/`healthKitSampleUUID` sind die
    /// einzigen Provenienz-Marker fuer eine automatisch aus Apple Health
    /// importierte Session (z.B. Adidas Running) — ohne Roundtrip-Schutz
    /// wuerde ein Backup/Restore diese Herkunft stillschweigend verlieren,
    /// und die Session saehe danach wie eine nativ erfasste aus.
    func testHealthKitImportProvenanceSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_500_000),
            endTime: Date(timeIntervalSince1970: 1_760_501_800),
            isCompleted: true, isAdHoc: true,
            importSourceName: "Adidas Running",
            healthKitSampleUUID: "3F2504E0-4F89-11D3-9A0C-0305E82C3301"
        )
        ctx.insert(session)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let importedSession = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        XCTAssertEqual(importedSession?.importSourceName, "Adidas Running")
        XCTAssertEqual(importedSession?.healthKitSampleUUID, "3F2504E0-4F89-11D3-9A0C-0305E82C3301")
    }

    /// `healthKitExportedAt` ist der lokale "behandelt"-Merker und massgeblich:
    /// Ein markiertes Training wird nie wieder exportiert, auch wenn sein Eintrag
    /// in Health geloescht wird. Er reist bewusst NICHT durch Backup/Restore:
    /// nach einem Restore gleicht der Export wieder mit Health ab (kein Doppel,
    /// solange die eigenen Workouts dort sichtbar sind).
    /// Ein Marker aus einem fremden Backup koennte ausserdem zu einem anderen
    /// Health-Konto gehoeren. Der Test haelt fest, dass die Spalte nicht
    /// versehentlich in workouts.csv landet.
    func testHealthKitExportMarkerIsNotPartOfTheBackup() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_600_000),
            endTime: Date(timeIntervalSince1970: 1_760_603_000),
            durationMinutes: 50, exerciseCount: 1, totalSets: 3, totalVolumeKg: 900,
            isCompleted: true,
            healthKitExportedAt: Date(timeIntervalSince1970: 1_760_700_000)
        )
        ctx.insert(session)
        try ctx.save()
        XCTAssertNotNil(session.healthKitExportedAt)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let importedSession = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        XCTAssertNotNil(importedSession, "die Session selbst muss ankommen")
        XCTAssertNil(importedSession?.healthKitExportedAt)
    }

    /// Bugfix (Nutzer-Feedback, Auf-Zeit-Resume): `forTimeCheckedRoundsRaw`
    /// nutzt bewusst den Platzhalter "-" statt eines leeren Strings fuer
    /// "gestartet, noch nichts abgehakt" - ein echter leerer String wuerde
    /// `CSVRow.optionalString` beim Import wieder zu `nil` normalisieren
    /// (siehe deren Doc-Kommentar) und damit "bereits gestartet" faelschlich
    /// zu "Vorlauf nie durchlaufen" machen. Deckt alle drei moeglichen
    /// Zustaende in einem Export/Import-Durchlauf ab: nie gestartet (nil),
    /// gestartet ohne Fortschritt ("-"), gestartet mit Fortschritt (echte
    /// Daten) - keiner darf durch den Roundtrip in einen anderen kippen.
    func testForTimeCheckedRoundsRawSurvivesRoundtripIncludingPlaceholder() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "WOD-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(
            name: "Auf Zeit Tag", weekday: 2, type: .fullBody, plan: plan,
            timeFormat: .forTime, timeCapMinutes: 20
        )
        ctx.insert(day)

        let startedButUnchecked = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_200_000),
            endTime: Date(timeIntervalSince1970: 1_760_200_600),
            isCompleted: false, dayName: "Auf Zeit Tag", day: day,
            timeFormatSnapshot: .forTime,
            forTimeCheckedRoundsRaw: "-"
        )
        ctx.insert(startedButUnchecked)

        let inProgress = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_300_000),
            endTime: Date(timeIntervalSince1970: 1_760_300_600),
            isCompleted: false, dayName: "Auf Zeit Tag", day: day,
            timeFormatSnapshot: .forTime,
            forTimeCheckedRoundsRaw: "0=2,1=1"
        )
        ctx.insert(inProgress)

        let neverStarted = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_760_400_000),
            endTime: Date(timeIntervalSince1970: 1_760_400_600),
            isCompleted: false, dayName: "Auf Zeit Tag", day: day,
            timeFormatSnapshot: .forTime
        )
        ctx.insert(neverStarted)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(
            FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startTime, order: .forward)])
        )
        XCTAssertEqual(imported.count, 3)
        XCTAssertEqual(imported[0].forTimeCheckedRoundsRaw, "-",
                       "Platzhalter fuer \"gestartet, 0 abgehakt\" darf nicht zu nil normalisiert werden")
        XCTAssertEqual(imported[1].forTimeCheckedRoundsRaw, "0=2,1=1")
        XCTAssertNil(imported[2].forTimeCheckedRoundsRaw, "nie gestartet muss nil bleiben")
    }

    /// Ein normaler Satz/Wiederholungs-Tag (kein Zeitformat) darf durch die
    /// neuen additiven Spalten nicht ploetzlich ein Zeitformat annehmen -
    /// leere Zelle muss zuverlaessig als nil ankommen, nicht als "amrap"
    /// o.ae. missinterpretiert werden.
    func testNormalDayStaysNilTimeFormatAfterRoundtrip() async throws {
        let source = try makeContainer()
        try seed(source.mainContext)
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let importedDay = try target.mainContext.fetch(FetchDescriptor<TrainingDay>()).first
        XCTAssertNil(importedDay?.timeFormat)
        XCTAssertNil(importedDay?.timeCapMinutes)
        let importedSession = try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first
        XCTAssertNil(importedSession?.timeFormatSnapshot)
        XCTAssertNil(importedSession?.roundsCompleted)
    }

    // MARK: - DEL-226 Trockenlauf

    /// Die Vorschau muss den Inhalt korrekt melden und dabei NICHTS schreiben.
    func testPreviewReportsContentWithoutTouchingData() async throws {
        let source = try makeContainer()
        try seed(source.mainContext)
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        // Ziel mit eigenem Bestand — der muss die Vorschau unveraendert
        // ueberleben.
        let target = try makeContainer()
        try seed(target.mainContext)
        let sessionsBefore = try target.mainContext.fetchCount(FetchDescriptor<WorkoutSession>())
        let logsBefore = try target.mainContext.fetchCount(FetchDescriptor<ExerciseLog>())

        let preview = try DataImportService.preview(zipData: bundle.data)

        XCTAssertEqual(preview.formatVersion, DataExportService.formatVersion)
        XCTAssertGreaterThan(preview.totalRows, 0)
        XCTAssertTrue(preview.containsActivePlan, "der Seed enthaelt einen aktiven Plan")
        XCTAssertEqual(preview.rowCountsByFile["workouts.csv"], 1)
        // 2 Logs der Session + 1 Orphan-Log aus dem Seed.
        XCTAssertEqual(preview.rowCountsByFile["workout_sets.csv"], 3)
        XCTAssertFalse(preview.nonEmptyFiles.isEmpty)

        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), sessionsBefore,
            "die Vorschau darf keine Sessions anlegen oder loeschen"
        )
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<ExerciseLog>()), logsBefore,
            "die Vorschau darf keine Logs anlegen oder loeschen"
        )
    }

    /// Ein kaputtes ZIP muss in der Vorschau scheitern — dort ist der Abbruch
    /// harmlos, weil noch nichts angefasst wurde.
    func testPreviewRejectsGarbage() async throws {
        XCTAssertThrowsError(
            try DataImportService.preview(zipData: Data("kein zip".utf8))
        )
    }

    /// Audit-Fund: eine nicht-UTF8-lesbare CSV-Datei im Backup wurde bisher
    /// identisch zu einer echten Leerdatei behandelt (0 Zeilen, stillschweigend
    /// aus `nonEmptyFiles` gefiltert) — der Nutzer sah vor einem destruktiven
    /// Replace-Import nie, dass eine Datei eigentlich Inhalt hatte, aber nicht
    /// lesbar war. Muss stattdessen in `unparsableFiles` auftauchen.
    func testPreviewFlagsUnparsableFileInsteadOfReportingZeroRows() throws {
        let metaData = try JSONSerialization.data(withJSONObject: [
            "formatVersion": "1.0.0",
            "exportedAt": "2026-11-28T00:00:00Z",
            "appVersion": "1.0",
        ])
        let validCSV = Data("id,name\n1,Test\n".utf8)
        // Ungueltige UTF-8-Bytefolge (einzelnes Fortsetzungs-Byte ohne
        // fuehrendes Byte) — String(data:encoding:.utf8) liefert dafuer nil.
        let corruptCSV = Data([0xC3, 0x28, 0xA0, 0xA1])

        let archive = try Archive(accessMode: .create)
        for (name, data) in [("meta.json", metaData), ("gear.csv", validCSV), ("settings.csv", corruptCSV)] {
            try archive.addEntry(
                with: name, type: .file,
                uncompressedSize: Int64(data.count), compressionMethod: .deflate,
                provider: { position, size in data.subdata(in: Int(position)..<min(Int(position) + size, data.count)) }
            )
        }
        guard let zipData = archive.data else { return XCTFail("Test-ZIP konnte nicht gebaut werden") }

        let preview = try DataImportService.preview(zipData: zipData)

        XCTAssertEqual(preview.unparsableFiles, ["settings.csv"])
        XCTAssertNil(preview.rowCountsByFile["settings.csv"], "eine nicht-lesbare Datei darf nicht als 0-Zeilen gezaehlt werden")
        XCTAssertFalse(preview.nonEmptyFiles.contains { $0.name == "settings.csv" })
        XCTAssertEqual(preview.rowCountsByFile["gear.csv"], 1, "eine echte, lesbare Datei bleibt unberuehrt")
    }

    /// Audit-Fund: ein valides ZIP mit einem vorhandenen, aber strukturell
    /// kaputten meta.json (truncated/kein valides JSON) warf vorher eine
    /// rohe `DecodingError` statt eines `ImportError`-Falls — die UI zeigte
    /// dadurch unlokalisierten Systemtext. Muss jetzt `.corruptStructure`
    /// werfen.
    func testPreviewThrowsCorruptStructureForBrokenMetaJSON() throws {
        let archive = try Archive(accessMode: .create)
        let brokenMeta = Data("{ das ist kein valides JSON".utf8)
        try archive.addEntry(
            with: "meta.json",
            type: .file,
            uncompressedSize: Int64(brokenMeta.count),
            provider: { position, size in
                brokenMeta.subdata(in: Int(position)..<Int(position) + size)
            }
        )
        guard let zipData = archive.data else {
            return XCTFail("Test-ZIP konnte nicht erzeugt werden")
        }

        XCTAssertThrowsError(try DataImportService.preview(zipData: zipData)) { error in
            guard let importError = error as? DataImportService.ImportError,
                  case .corruptStructure = importError else {
                return XCTFail("erwartet .corruptStructure, bekam \(error)")
            }
        }
    }

    // MARK: - Bugfix (Audit): "alles ausblenden" im Roundtrip

    /// `activeDashboardWidgetsRaw`/`heroMetricSlotsRaw` sind beide leer ein
    /// gueltiger, bewusst vom User gewaehlter Zustand (siehe
    /// `DashboardSettingsView` - dort laesst sich jedes Widget/jeder
    /// Hero-Slot einzeln bis auf null abwaehlen). `importProfile` konnte
    /// "Spalte existiert, Wert ist bewusst leer" bisher nicht von "alter
    /// Export kannte die Spalte noch nicht" unterscheiden (`row["..."]`
    /// liefert fuer beide `""`) und ueberschrieb eine bewusst geleerte Liste
    /// nach jedem Restore stillschweigend mit dem nicht-leeren
    /// Konstruktor-Default.
    func testEmptyDashboardWidgetsAndHeroSlotsSurviveRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        profile.activeDashboardWidgetsRaw = []
        profile.heroMetricSlotsRaw = []
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.activeDashboardWidgetsRaw, [],
                       "bewusst leere Dashboard-Widget-Liste darf nach dem Restore nicht auf den Default zurueckspringen")
        XCTAssertEqual(imported?.heroMetricSlotsRaw, [],
                       "bewusst leere Hero-Metric-Liste darf nach dem Restore nicht auf den Default zurueckspringen")
    }

    /// Audit-Fund (Deltiq-Ernaehrungsassistent): die 4 Tagesziel-Felder
    /// fehlten in `buildProfile`'s CSV-Spalten — ein Backup/Restore liess
    /// sie stillschweigend verschwinden, auch wenn das `UserBodyProfile`-
    /// Objekt selbst korrekt wiederhergestellt wurde.
    func testNutritionGoalFieldsSurviveRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        profile.dailyCalorieGoalKcal = 2_400
        profile.dailyProteinGoalG = 160
        profile.dailyCarbGoalG = 250.5
        profile.dailyFatGoalG = 80
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let imported = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first)
        XCTAssertEqual(imported.dailyCalorieGoalKcal, 2_400)
        XCTAssertEqual(imported.dailyProteinGoalG, 160)
        XCTAssertEqual(imported.dailyCarbGoalG, 250.5)
        XCTAssertEqual(imported.dailyFatGoalG, 80)
    }

    /// Audit-Fund (Deltiq-Ernaehrungsassistent): `MealEntry`/`MealItem`
    /// fehlten komplett im Export/Import — ein Backup/Restore verlor den
    /// gesamten Ernaehrungs-Log eines Nutzers.
    func testMealsAndItemsSurviveExportImportRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let meal = MealEntry(date: Date(timeIntervalSince1970: 1_750_100_000), mealType: .lunch)
        ctx.insert(meal)
        ctx.insert(MealItem(
            catalogID: "chicken_breast", nameSnapshot: "Haehnchenbrust", quantity: 150, unit: .gram,
            nutrients: NutrientValues(kcal: 248, proteinG: 46.5, carbsG: 0, fatG: 5.4), meal: meal
        ))
        ctx.insert(MealItem(
            catalogID: nil, nameSnapshot: "Freier Eintrag", quantity: 1, unit: .piece,
            nutrients: NutrientValues(kcal: 300, proteinG: 10, carbsG: 30, fatG: 12), meal: meal
        ))
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )
        XCTAssertEqual(result.errorRows, 0)

        let tctx = target.mainContext
        XCTAssertEqual(try tctx.fetchCount(FetchDescriptor<MealEntry>()), 1)
        XCTAssertEqual(try tctx.fetchCount(FetchDescriptor<MealItem>()), 2)

        let importedMeal = try XCTUnwrap(try tctx.fetch(FetchDescriptor<MealEntry>()).first)
        XCTAssertEqual(importedMeal.mealType, .lunch)
        XCTAssertEqual(importedMeal.items.count, 2, "meal_id-FK muss ueber die idMap resolven")

        let chicken = try XCTUnwrap(importedMeal.items.first { $0.catalogID == "chicken_breast" })
        XCTAssertEqual(chicken.nameSnapshot, "Haehnchenbrust")
        XCTAssertEqual(chicken.quantity, 150)
        XCTAssertEqual(chicken.unit, .gram)
        XCTAssertEqual(chicken.kcalSnapshot, 248)
        XCTAssertEqual(chicken.proteinGSnapshot, 46.5)

        let freeEntry = try XCTUnwrap(importedMeal.items.first { $0.catalogID == nil })
        XCTAssertEqual(freeEntry.nameSnapshot, "Freier Eintrag")
        XCTAssertEqual(freeEntry.unit, .piece)
    }

    /// Audit-Fund (Modul Export/Import/Backup): `importMeals` registriert
    /// laut eigenem Funktionskommentar JEDE Zeile (neu ODER Duplikat) in
    /// `idMap`, damit `importMealItems` (Pass 2) den `meal_id`-FK aufloesen
    /// kann — tut das aber NICHT, wenn `date_utc` fehlt/ungueltig ist (die
    /// Zeile wird nur als RowError vermerkt, ohne idMap-Eintrag). Ein
    /// darauf verweisendes MealItem landete dadurch stillschweigend mit
    /// `meal: nil` in der DB, ohne jede Zeile in errors.csv. Fix: gleiches
    /// orphan-Hinweis-Muster wie bei plan_id/day_id/session_id (loggen,
    /// aber trotzdem importieren statt Daten unsichtbar zu verlieren).
    ///
    /// Simuliert ein beschaedigtes Backup, indem aus einem echten Export
    /// gezielt nur der `date_utc`-Wert in meals.csv zerstoert wird — der
    /// Rest der ZIP (meta.json, meal_items.csv, Header) bleibt echt/valide.
    func testMealItemWithOrphanedMealIDIsImportedWithOrphanHintInsteadOfSilentNilMeal() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let mealDate = Date(timeIntervalSince1970: 1_750_100_000)
        let meal = MealEntry(date: mealDate, mealType: .lunch)
        ctx.insert(meal)
        ctx.insert(MealItem(
            catalogID: nil, nameSnapshot: "Verwaistes Item", quantity: 1, unit: .piece,
            nutrients: NutrientValues(kcal: 100, proteinG: 5, carbsG: 10, fatG: 2), meal: meal
        ))
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let zipURL = tmp.appendingPathComponent("in.zip")
        try bundle.data.write(to: zipURL)
        let extractedDir = tmp.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractedDir, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: zipURL, to: extractedDir)

        // Nur den date_utc-Wert zerstoeren — per exaktem String-Ersetzen
        // statt CSV-Spalten-Annahmen, damit der Test gegen Format-Details
        // (Quoting, Zeilenenden) robust bleibt.
        let mealsCSVURL = extractedDir.appendingPathComponent("meals.csv")
        let originalText = try String(contentsOf: mealsCSVURL, encoding: .utf8)
        let isoDate = CSVWriter.iso8601(mealDate)
        let corruptedText = originalText.replacingOccurrences(of: isoDate, with: "NICHT_EIN_DATUM")
        XCTAssertNotEqual(corruptedText, originalText, "Sanity: date_utc muss tatsaechlich getroffen worden sein")
        try corruptedText.write(to: mealsCSVURL, atomically: true, encoding: .utf8)

        let corruptedZipURL = tmp.appendingPathComponent("out.zip")
        try FileManager.default.zipItem(at: extractedDir, to: corruptedZipURL, shouldKeepParent: false)
        let corruptedZipData = try Data(contentsOf: corruptedZipURL)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: corruptedZipData, context: target.mainContext, strategy: .appendOnly
        )

        let tctx = target.mainContext
        XCTAssertEqual(try tctx.fetchCount(FetchDescriptor<MealEntry>()), 0, "die kaputte meals.csv-Zeile wird verworfen")
        XCTAssertEqual(try tctx.fetchCount(FetchDescriptor<MealItem>()), 1, "das Item wird trotzdem importiert (orphan statt verloren)")

        let item = try XCTUnwrap(try tctx.fetch(FetchDescriptor<MealItem>()).first)
        XCTAssertNil(item.meal, "meal_id war unaufloesbar -> Item bleibt orphan")

        let errorsText = try XCTUnwrap(result.errorsCSV.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(errorsText.contains("not found"), "ein Hinweis auf die unaufloesbare meal_id muss in errors.csv stehen, nicht nur auf das verworfene Datum")
    }

    /// OFF-01 (docs/AUDIT_2026-10-23_DELTIQ.md): Unbekannte Naehrwerte
    /// ueberleben einen Export/Import-Roundtrip als unbekannt — sie werden
    /// NICHT zu 0. Frueher hätte `?? 0` beim Import aus jedem fehlenden Wert
    /// stillschweigend eine 0 gemacht.
    func testUnknownNutrientValuesSurviveExportImportRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let partial = FoodCatalogEntry(
            displayName: "Teilprodukt",
            source: .onlineImported,
            category: .other,
            kcalPer100g: 250,
            proteinPer100g: nil,
            carbsPer100g: 12,
            fatPer100g: nil
        )
        ctx.insert(partial)

        let meal = MealEntry(date: Date(timeIntervalSince1970: 1_750_100_000), mealType: .snack)
        ctx.insert(meal)
        ctx.insert(MealItem(
            catalogID: partial.catalogID, nameSnapshot: "Teilprodukt", quantity: 100, unit: .gram,
            nutrients: NutrientValues(kcal: 250, proteinG: nil, carbsG: 12, fatG: nil), meal: meal
        ))
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )
        XCTAssertEqual(result.errorRows, 0)

        let tctx = target.mainContext

        // Nur DIESER Eintrag (der Container ist frisch).
        let importedEntry = try XCTUnwrap(
            try tctx.fetch(FetchDescriptor<FoodCatalogEntry>()).first { $0.displayName == "Teilprodukt" }
        )
        XCTAssertEqual(importedEntry.displayName, "Teilprodukt")
        XCTAssertEqual(importedEntry.nutrientsPer100g.kcal.value, 250)
        XCTAssertEqual(importedEntry.nutrientsPer100g.carbsG.value, 12)
        XCTAssertTrue(importedEntry.nutrientsPer100g.proteinG.isUnknown)
        XCTAssertTrue(importedEntry.nutrientsPer100g.fatG.isUnknown)

        let importedItem = try XCTUnwrap(try tctx.fetch(FetchDescriptor<MealItem>()).first)
        XCTAssertEqual(importedItem.nutrientsSnapshot.kcal.value, 250)
        XCTAssertEqual(importedItem.nutrientsSnapshot.carbsG.value, 12)
        XCTAssertTrue(importedItem.nutrientsSnapshot.proteinG.isUnknown, "fehlendes Protein darf nach dem Restore nicht 0 sein")
        XCTAssertTrue(importedItem.nutrientsSnapshot.fatG.isUnknown, "fehlendes Fett darf nach dem Restore nicht 0 sein")
    }

    // Smart-Onboarding-Epic: `experience_track` ist eine additive CSV-Spalte
    // (ans Ende des Headers angehaengt) — ein gesetzter Wert muss Backup/
    // Restore ueberleben, sonst verliert ein Nutzer seine abgeleitete oder
    // im Onboarding gewaehlte Einstufung bei jedem Restore.
    func testExperienceTrackSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        profile.experienceTrack = .returner
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.experienceTrack, .returner)
    }

    /// Ohne gesetzten Track (z.B. frisch angelegtes Profil, Backfill lief
    /// noch nicht) bleibt die Spalte leer und bleibt `nil` — ein Restore darf
    /// nicht versehentlich `.experienced` oder sonst einen Wert erfinden.
    func testExperienceTrackDefaultsToNilOnRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertNil(imported?.experienceTrack)
    }

    // MARK: - Smart-Onboarding-Epic Phase 2: equipmentProfile (dreiwertige Equipment-Erfassung)

    func testEquipmentProfileSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        profile.equipmentProfile = UserEquipmentProfile(
            availability: [.kettlebell: .available, .adjustableBench: .unavailable, .pullUpBar: .available],
            counts: [.kettlebell: 1]
        )
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .kettlebell), .available)
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .adjustableBench), .unavailable)
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .pullUpBar), .available)
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .barbell), .unknown)
        XCTAssertEqual(imported?.equipmentProfile.count(for: .kettlebell), 1)
    }

    /// Korrektur V5: eine explizite "Weiß ich nicht"-Aussage (Bank/
    /// Klimmzugstange im `EquipmentProfileEditor`) muss den vollen CSV-
    /// Export/Import-Rundlauf ueberleben — nicht nur den reinen In-Memory-
    /// Setter/Getter von `UserBodyProfileTests`. Vor dem Fix gab es dafuer
    /// gar keine eigene CSV-Spalte: `.unknown` landete in keiner der beiden
    /// bestehenden Listen und war nach dem Export/Import nicht mehr von
    /// einem nie angefassten Item unterscheidbar.
    func testExplicitlyUnknownEquipmentSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        profile.equipmentProfile = UserEquipmentProfile(
            availability: [.adjustableBench: .unknown, .pullUpBar: .unknown, .kettlebell: .available]
        )
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .adjustableBench), .unknown)
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .pullUpBar), .unknown)
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .kettlebell), .available)

        // Die eigentliche Regression: nach dem Rundlauf muss die explizite
        // "weiß ich nicht"-Aussage auch die anschliessende vollstaendige
        // Bestaetigung ueberleben (siehe `UserBodyProfileTests.
        // testExplicitlyUnknownBenchSurvivesConfirmEquipmentProfileCompleteThroughPersistence`
        // fuer denselben Vertrag ohne den CSV-Rundlauf dazwischen).
        imported?.confirmEquipmentProfileComplete()
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .adjustableBench), .unknown,
                       "Explizit 'weiß ich nicht' darf auch nach Export/Import nicht zu 'nicht vorhanden' kippen")
        XCTAssertEqual(imported?.equipmentProfile.availability(for: .barbell), .unavailable,
                       "Ein wirklich nie angefasstes Item kippt weiterhin wie gewohnt zu unavailable")
    }

    /// Entspricht einem Bestandsprofil von vor dieser Phase: die drei neuen
    /// Spalten fehlen im Export schlicht nicht (sie werden immer mit-
    /// geschrieben), aber ein Profil, das die Felder nie gesetzt hat, muss
    /// nach dem Rundlauf weiterhin ueberall `.unknown` liefern — kein Restore
    /// darf `.unavailable` erfinden.
    func testEquipmentProfileDefaultsToAllUnknownOnRoundtripForUntouchedProfile() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        for item in EquipmentItem.allCases {
            XCTAssertEqual(imported?.equipmentProfile.availability(for: item), .unknown)
        }
    }

    /// Smart-Onboarding-Epic Phase 3: die neue Bestaetigungs-Flag muss den
    /// Rundlauf ueberleben — sonst wuerde ein Restore eine bereits
    /// abgeschlossene Erfassung wieder als "offen" erscheinen lassen.
    func testEquipmentProfileConfirmedCompleteSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        profile.confirmBodyweightOnly()
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.equipmentProfileConfirmedComplete, true)
        XCTAssertEqual(imported?.equipmentPreferences, [.bodyweight])
        for item in EquipmentItem.allCases {
            XCTAssertEqual(imported?.equipmentProfile.availability(for: item), .unavailable)
        }
    }

    /// Die Liste eines nicht gewaehlten Orts reist mit: Home-Gym-Liste, Trainingsort Gym, sichern, zurueckspielen.
    func testStoredLocationListSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .homeGym
        )
        ctx.insert(profile)
        profile.equipmentProfile = UserEquipmentProfile(availability: [.dumbbell: .available], counts: [.dumbbell: 2])
        profile.confirmEquipmentProfileComplete()
        let homeList = LocationEquipment(profile: profile.equipmentProfile, confirmedComplete: true)
        profile.switchTrainingLocation(to: .gym)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.environment, .gym)
        XCTAssertEqual(imported?.equipment(at: .homeGym), homeList)
    }

    /// Eine Sicherung ohne die Spalte fuer die Orte laesst die abgelegten Listen stehen.
    func testOlderBackupKeepsTheStoredLocationLists() async throws {
        let target = try makeContainer()
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .homeGym
        )
        target.mainContext.insert(profile)
        profile.confirmBodyweightOnly()
        profile.switchTrainingLocation(to: .gym)
        try target.mainContext.save()
        let stored = profile.equipmentByLocationRaw

        _ = try await DataImportService.performImport(
            zipData: try profileOnlyBackup(
                "id,birth_date,height_cm,profile,environment\r\nP,1990-01-01T00:00:00.000Z,172,male,gym\r\n"),
            context: target.mainContext, strategy: .appendOnly)

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertFalse(stored.isEmpty)
        XCTAssertEqual(imported?.equipmentByLocationRaw, stored)
    }

    /// Eine Sicherung mit Ausstattung fuer einen anderen Ort ueberschreibt nicht die Liste des bisherigen Orts.
    func testImportingAnotherLocationStoresTheCurrentList() async throws {
        let target = try makeContainer()
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .homeGym
        )
        target.mainContext.insert(profile)
        profile.equipmentProfile = UserEquipmentProfile(availability: [.dumbbell: .available])
        profile.confirmEquipmentProfileComplete()
        try target.mainContext.save()
        let homeList = LocationEquipment(profile: profile.equipmentProfile, confirmedComplete: true)

        // Die Spalte fuer die Orte ist da, nennt aber keine Liste: auch dann bleibt die abgelegte stehen.
        _ = try await DataImportService.performImport(
            zipData: try profileOnlyBackup(
                "id,birth_date,height_cm,profile,environment,equipment_available_items,equipment_by_location\r\n"
                    + "P,1990-01-01T00:00:00.000Z,172,male,gym,barbell,\r\n"),
            context: target.mainContext, strategy: .appendOnly)

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.equipment(at: .homeGym), homeList)
        XCTAssertEqual(imported?.equipmentAvailableItemsRaw, ["barbell"])
    }

    private func profileOnlyBackup(_ csv: String) throws -> Data {
        let files = [
            ("meta.json", #"{"formatVersion":"1.0.0","exportedAt":"2026-11-28T00:00:00Z","appVersion":"1.0"}"#),
            ("profile.csv", csv)
        ]
        let archive = try Archive(accessMode: .create)
        for (name, text) in files {
            let data = Data(text.utf8)
            try archive.addEntry(
                with: name, type: .file,
                uncompressedSize: Int64(data.count), compressionMethod: .deflate,
                provider: { position, size in data.subdata(in: Int(position)..<min(Int(position) + size, data.count)) }
            )
        }
        return try XCTUnwrap(archive.data)
    }

    // Start-Check-Epic: Core-Pflichttest 2 ("Jede Testvariante kann
    // gespeichert, exportiert und importiert werden") + 8 ("Backward
    // compatibility: bestehender User ohne Baseline bleibt unveraendert").

    /// Ein VOLLSTAENDIGER Check (alle fuenf Bewegungsfamilien + beide
    /// Selbsteinschaetzungs-Fallbacks gesetzt) muss 1:1 ueberleben.
    func testFullBaselineAssessmentSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        let assessment = BaselineAssessment(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            source: .guidedTest,
            safetyStatus: .clear,
            pushUp: PushUpAssessment(variant: .knees, cleanReps: 8),
            chairSquat: ChairSquatAssessment(cleanReps: 12, durationSeconds: 30),
            pull: PullAssessment(variant: .latPulldown, cleanReps: 10, loadKg: 35.5, rir: 2.5),
            plank: PlankAssessment(seconds: 42),
            cardio: CardioBaseline(answer: .canJogEasy10Min),
            pushSelfAssessment: .canButStrenuous,
            legsSelfAssessment: .easy,
            pullSelfAssessment: .unsureNoCleanRep,
            desiredFirstWeekIntensity: .veryEasy
        )
        profile.baselineAssessment = assessment
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.baselineAssessment, assessment)
    }

    /// Ein TEILWEISE ausgefuellter Check (nur Push-up getestet, Rest nil)
    /// darf beim Restore nichts erfinden.
    func testPartialBaselineAssessmentSurvivesRoundtripWithNilFieldsIntact() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        let assessment = BaselineAssessment(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            source: .selfAssessment,
            safetyStatus: .flagged,
            pushUp: PushUpAssessment(variant: .standard, cleanReps: 15)
        )
        profile.baselineAssessment = assessment
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertEqual(imported?.baselineAssessment, assessment)
        XCTAssertNil(imported?.baselineAssessment?.chairSquat)
        XCTAssertNil(imported?.baselineAssessment?.pull)
        XCTAssertNil(imported?.baselineAssessment?.plank)
        XCTAssertNil(imported?.baselineAssessment?.cardio)
    }

    /// Bestandsnutzer OHNE Check (Default-Zustand) bleiben unveraendert —
    /// kein Restore darf versehentlich einen Check erfinden.
    func testNoBaselineAssessmentStaysNilOnRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        ctx.insert(profile)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<UserBodyProfile>()).first
        XCTAssertNil(imported?.baselineAssessment)
    }

    // Handoff "Lauf-Coaching - Machbarkeits-Check": generationSource muss
    // ein Backup/Restore ueberleben, sonst haelt die "bereits angenommen"-
    // Erkennung (bzw. hier: die zugrundeliegende Herkunfts-Markierung) einen
    // Restore nicht durch.
    func testGenerationSourceSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Cardio-Coach-Plan", programType: "custom", isActive: false)
        plan.generationSource = .cardioCoach
        ctx.insert(plan)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        XCTAssertEqual(imported?.generationSource, .cardioCoach)
    }

    func testGenerationSourceDefaultsToManualOnRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Handangelegter Plan", programType: "custom", isActive: false)
        ctx.insert(plan)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        XCTAssertEqual(imported?.generationSource, .manual)
    }

    // MARK: - P6.1 (Plan-Versionierung): activatedAt

    func testActivatedAtSurvivesRoundtripForAnActivePlan() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Aktiver Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        try ctx.save()
        let originalActivatedAt = try XCTUnwrap(plan.activatedAt, "Init muss bei isActive:true automatisch stempeln")

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        let importedActivatedAt = try XCTUnwrap(imported?.activatedAt)
        XCTAssertEqual(importedActivatedAt.timeIntervalSince1970, originalActivatedAt.timeIntervalSince1970, accuracy: 1.0)
    }

    func testActivatedAtDefaultsToNilOnRoundtripForANeverActivatedPlan() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Nie aktivierter Plan", programType: "custom", isActive: false)
        ctx.insert(plan)
        try ctx.save()
        XCTAssertNil(plan.activatedAt)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        XCTAssertNil(imported?.activatedAt)
    }

    /// Haertet genau den Fund, der beim Entwurf dieses Felds beinahe
    /// passiert waere: DEL-225s `mayActivate`-Regel kann einen laut Backup
    /// aktiven Plan beim Import auf `isActive = false` zuruecksetzen (wenn
    /// das Zielgeraet bereits einen anderen aktiven Plan hat). `activatedAt`
    /// darf davon UNBERUEHRT bleiben — weder auf `nil` noch auf "jetzt"
    /// zurueckfallen, sondern den echten, historischen Wert aus dem Backup
    /// behalten, auch wenn der Plan importiert gerade inaktiv ankommt.
    func testActivatedAtSurvivesEvenWhenImportSuppressesActivationDueToExistingActivePlan() async throws {
        let source = try makeContainer()
        let sourceCtx = source.mainContext
        let historicalPlan = TrainingPlan(name: "Historisch aktiver Plan", programType: "custom", isActive: true)
        sourceCtx.insert(historicalPlan)
        try sourceCtx.save()
        let historicalActivatedAt = try XCTUnwrap(historicalPlan.activatedAt)

        let bundle = try DataExportService.makeExport(context: sourceCtx)

        let target = try makeContainer()
        let targetCtx = target.mainContext
        let alreadyActiveOnTarget = TrainingPlan(name: "Bereits aktiv auf dem Zielgeraet", programType: "custom", isActive: true)
        targetCtx.insert(alreadyActiveOnTarget)
        try targetCtx.save()

        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: targetCtx,
            strategy: .appendOnly
        )

        let imported = try targetCtx.fetch(FetchDescriptor<TrainingPlan>())
            .first { $0.name == "Historisch aktiver Plan" }
        XCTAssertEqual(imported?.isActive, false, "mayActivate muss den Import korrekt auf inaktiv setzen")
        let importedActivatedAt = try XCTUnwrap(imported?.activatedAt, "activatedAt darf trotz unterdrueckter Aktivierung nicht verloren gehen")
        XCTAssertEqual(importedActivatedAt.timeIntervalSince1970, historicalActivatedAt.timeIntervalSince1970, accuracy: 1.0)
    }

    // MARK: - P7.3: Review-Zustandsfeld (reviewCompletedAt/reviewDecision/reviewObservationStartedAt)

    func testReviewCompletionStateSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Abgeschlossener Rückblick", programType: "custom", isActive: true)
        ctx.insert(plan)
        try ctx.save()
        let completedAt = Date(timeIntervalSince1970: 1_700_000_000)
        FourWeekReviewDueStatus.completeCurrentBlock(
            for: plan,
            expectedBlockStart: FourWeekReviewDueStatus.currentBlockStart(for: plan),
            decision: .actionTaken,
            shownReview: FourWeekReviewOrchestrator.Review(
                participation: .notReliablyEvaluable(.activationStartUnknown),
                outcome: .keepAsIs,
                dataGaps: []
            ),
            now: completedAt,
            in: ctx
        )

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        let importedCompletedAt = try XCTUnwrap(imported?.reviewCompletedAt)
        XCTAssertEqual(importedCompletedAt.timeIntervalSince1970, 1_700_000_000, accuracy: 1.0)
        XCTAssertEqual(imported?.reviewDecision, .actionTaken)

        // P8 Stufe 3: die Blockhistorie selbst (nicht nur die Altfelder)
        // überlebt denselben Roundtrip.
        let importedPlan = try XCTUnwrap(imported)
        let importedHistory = FourWeekReviewDueStatus.history(for: importedPlan)
        XCTAssertEqual(importedHistory.count, 1)
        XCTAssertEqual(importedHistory[0].completedAt.timeIntervalSince1970, 1_700_000_000, accuracy: 1.0)
        XCTAssertEqual(importedHistory[0].decision, .actionTaken)
        XCTAssertEqual(importedHistory[0].shownOutcome, .keepAsIs)
    }

    /// Ein Backup von vor P8 Stufe 3 hat die neue Spalte nicht — der Import
    /// darf dann weder abstürzen noch eine Blockhistorie erfinden. Die drei
    /// Altfelder bleiben die einzige bekannte Grundlage (siehe
    /// `FourWeekReviewDueStatus.history(for:)`).
    func testBlockReviewHistorySurvivesRoundtripAndIsAbsentWithoutAnyCompletion() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Noch kein Block abgeschlossen", programType: "custom", isActive: true)
        plan.activatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        ctx.insert(plan)
        try ctx.save()
        XCTAssertNil(plan.blockReviewHistoryJSON)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first)
        XCTAssertNil(imported.blockReviewHistoryJSON)
        XCTAssertTrue(FourWeekReviewDueStatus.history(for: imported).isEmpty, "keine erfundene Blockhistorie ohne jeden Abschluss")
    }

    /// Ein Backup von vor P7.3 (bzw. ein Plan, dessen Rückblick nie
    /// abgeschlossen wurde) darf NIE einen erfundenen Abschluss oder
    /// Beobachtungsbeginn bekommen — alle drei Felder bleiben `nil`.
    func testReviewStateFieldsDefaultToNilOnRoundtripWhenNeverReviewed() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        let plan = TrainingPlan(name: "Nie überprüft", programType: "custom", isActive: true)
        ctx.insert(plan)
        try ctx.save()
        XCTAssertNil(plan.reviewCompletedAt)
        XCTAssertNil(plan.reviewDecision)
        XCTAssertNil(plan.reviewObservationStartedAt)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        XCTAssertNil(imported?.reviewCompletedAt)
        XCTAssertNil(imported?.reviewDecision)
        XCTAssertNil(imported?.reviewObservationStartedAt)
    }

    func testReviewObservationStartedAtFallbackSurvivesRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext

        // Simuliert einen Altbestand-Plan ohne activatedAt, fuer den bereits
        // einmal ein Beobachtungs-Fallback angelegt wurde.
        let plan = TrainingPlan(name: "Altbestand ohne Zeitanker", programType: "custom", isActive: true)
        plan.activatedAt = nil
        ctx.insert(plan)
        try ctx.save()
        FourWeekReviewDueStatus.establishObservationAnchorsIfNeeded(in: ctx, now: Date(timeIntervalSince1970: 1_600_000_000))
        let originalObservationStart = try XCTUnwrap(plan.reviewObservationStartedAt)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data,
            context: target.mainContext,
            strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first
        XCTAssertNil(imported?.activatedAt)
        let importedObservationStart = try XCTUnwrap(imported?.reviewObservationStartedAt)
        XCTAssertEqual(importedObservationStart.timeIntervalSince1970, originalObservationStart.timeIntervalSince1970, accuracy: 1.0)
    }

    // MARK: - P6.3: PeriodicCheckIn (Häufigkeit/Dauer/Beschwerden/Ziel)

    /// Gemischter Fall — manche Fragen beantwortet, manche bewusst
    /// übersprungen. Beweist, dass `nil` (übersprungen) und ein echter Wert
    /// unabhängig voneinander pro Feld überleben, nicht alles-oder-nichts.
    func testPeriodicCheckInPartialAnswersSurviveRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let checkIn = PeriodicCheckIn(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            frequencyFeedback: .asPlanned,
            durationFeedback: nil,
            hadComplaints: true,
            complaintsNote: "Knie zwickt leicht",
            goalStillCurrent: nil,
            exertionFeedback: .tooHard
        )
        ctx.insert(checkIn)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let imported = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<PeriodicCheckIn>()).first)
        XCTAssertEqual(imported.frequencyFeedback, .asPlanned)
        XCTAssertNil(imported.durationFeedback, "uebersprungene Frage bleibt nil, nicht ein geratener Default")
        XCTAssertEqual(imported.hadComplaints, true)
        XCTAssertEqual(imported.complaintsNote, "Knie zwickt leicht")
        XCTAssertNil(imported.goalStillCurrent)
        XCTAssertEqual(imported.exertionFeedback, .tooHard)
    }

    /// Regressionsschutz fuer genau die Falle, die beim Bau vermieden werden
    /// musste: `CSVRow.bool(_:)` liest eine leere Spalte als `false` (etab-
    /// liertes Verhalten fuer Bestandsfelder) — fuer die beiden echten
    /// Ja/Nein-Fragen dieses Features waere das eine stille Umdeutung von
    /// "uebersprungen" zu "Nein". Ein komplett uebersprungener Rueckblick
    /// (alle fuenf Fragen `nil`) muss nach Export+Import weiterhin FUENF MAL
    /// `nil` liefern, nie `false`/0.
    func testPeriodicCheckInFullySkippedStaysNilNotFalseAfterRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let checkIn = PeriodicCheckIn(date: Date(timeIntervalSince1970: 1_700_000_000))
        ctx.insert(checkIn)
        try ctx.save()
        XCTAssertNil(checkIn.hadComplaints)
        XCTAssertNil(checkIn.goalStillCurrent)
        XCTAssertNil(checkIn.exertionFeedback)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let imported = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<PeriodicCheckIn>()).first)
        XCTAssertNil(imported.frequencyFeedback)
        XCTAssertNil(imported.durationFeedback)
        XCTAssertNil(imported.hadComplaints, "darf nach dem Roundtrip nicht faelschlich 'false' werden")
        XCTAssertNil(imported.complaintsNote)
        XCTAssertNil(imported.goalStillCurrent, "darf nach dem Roundtrip nicht faelschlich 'false' werden")
        XCTAssertNil(imported.exertionFeedback, "darf nach dem Roundtrip nicht faelschlich auf .appropriate o.ae. erraten werden")
    }

    /// Audit-Fund: `complaintsNote` ist Freitext, aber der Dedup-Key nutzte
    /// denselben "-"-Platzhalter wie fuer uebersprungene (nil) Antworten — eine
    /// woertliche Notiz "-" kollidierte dadurch mit einem Check-in, das die
    /// Frage komplett uebersprungen hat. Zwei inhaltlich unterschiedliche
    /// Check-ins mit identischem Zeitstempel/identischen uebrigen Antworten
    /// muessen beide erhalten bleiben, nicht eines als Duplikat uebersprungen.
    func testPeriodicCheckInLiteralDashNoteDoesNotCollideWithSkippedNote() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let withDashNote = PeriodicCheckIn(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            frequencyFeedback: .asPlanned,
            durationFeedback: nil,
            hadComplaints: true,
            complaintsNote: "-",
            goalStillCurrent: nil,
            exertionFeedback: .tooHard
        )
        let withSkippedNote = PeriodicCheckIn(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            frequencyFeedback: .asPlanned,
            durationFeedback: nil,
            hadComplaints: true,
            complaintsNote: nil,
            goalStillCurrent: nil,
            exertionFeedback: .tooHard
        )
        ctx.insert(withDashNote)
        ctx.insert(withSkippedNote)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let imported = try target.mainContext.fetch(FetchDescriptor<PeriodicCheckIn>())
        XCTAssertEqual(imported.count, 2, "woertliches '-' als Notiz darf nicht mit einer uebersprungenen Notiz (nil) kollidieren")
        XCTAssertTrue(imported.contains { $0.complaintsNote == "-" })
        XCTAssertTrue(imported.contains { $0.complaintsNote == nil })
    }

    /// Daten-/Exportkompatibilitäts-Checkpoint für das gesamte P6-Paket:
    /// P6.1 (`TrainingPlan.activatedAt`), P6.2 (liest nur, schreibt nichts
    /// Eigenes) und P6.3 (`PeriodicCheckIn`) wurden bisher nur isoliert in
    /// ihren jeweils eigenen Minimal-Fixtures roundtrip-getestet. Dieser Test
    /// exportiert einen aktiven Plan MIT `activatedAt` und einen
    /// `PeriodicCheckIn` GEMEINSAM in einem einzigen Bundle und bestätigt,
    /// dass beide additiven Erweiterungen nebeneinander, ohne gegenseitige
    /// Beeinflussung, denselben Import-Lauf überstehen.
    func testP6CombinedPlanActivationAndPeriodicCheckInCoexistInOneRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let plan = TrainingPlan(name: "P6-Kombi-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let checkIn = PeriodicCheckIn(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            frequencyFeedback: .moreThanPlanned,
            durationFeedback: .justRight,
            hadComplaints: false,
            goalStillCurrent: true,
            exertionFeedback: .appropriate
        )
        ctx.insert(checkIn)
        try ctx.save()
        let activatedAt = try XCTUnwrap(plan.activatedAt)

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )
        XCTAssertEqual(result.errorRows, 0)

        let importedPlan = try XCTUnwrap(
            try target.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first { $0.name == "P6-Kombi-Plan" }
        )
        let importedActivatedAt = try XCTUnwrap(importedPlan.activatedAt)
        XCTAssertEqual(importedActivatedAt.timeIntervalSince1970, activatedAt.timeIntervalSince1970, accuracy: 1.0)

        let importedCheckIn = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<PeriodicCheckIn>()).first)
        XCTAssertEqual(importedCheckIn.frequencyFeedback, .moreThanPlanned)
        XCTAssertEqual(importedCheckIn.durationFeedback, .justRight)
        XCTAssertEqual(importedCheckIn.hadComplaints, false, "echtes 'Nein' darf nicht mit uebersprungen (nil) verwechselt werden")
        XCTAssertEqual(importedCheckIn.goalStillCurrent, true)
        XCTAssertEqual(importedCheckIn.exertionFeedback, .appropriate)
    }

    // MARK: - Settings-Epic Phase 5

    /// Befund-Aufhaenger: "grosse Historie". Beweist, dass der neue Off-Main-
    /// Pfad (`makeExportAsync`, ZIP-Kompression per `Task.detached`) bei
    /// echtem Datenvolumen exakt dieselben Daten liefert wie der bisherige
    /// synchrone Pfad — die Sendable-Snapshot-Aufteilung (Fetch+CSV-Bau
    /// bleibt auf dem Context-Actor, nur die Kompression wandert) darf die
    /// Zeilen nicht verlieren oder verdoppeln.
    func testAsyncExportAtVolumeRoundtripsCompletely() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 700_000_000),
            heightCm: 180, profile: .male, goalWeightKg: 90, environment: .gym
        )
        ctx.insert(profile)
        let plan = TrainingPlan(name: "Volumen-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Ganzkoerper", weekday: 1, type: .fullBody, plan: plan)
        ctx.insert(day)
        let exercise = Exercise(name: "Kreuzheben", sets: 3, suggestedWeight: 100, day: day)
        ctx.insert(exercise)

        let sessionCount = 250
        for i in 0..<sessionCount {
            let start = Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 86_400)
            let session = WorkoutSession(
                startTime: start, endTime: start.addingTimeInterval(3_600),
                durationMinutes: 60, exerciseCount: 1, totalSets: 3,
                totalVolumeKg: 900, isCompleted: true, day: day
            )
            ctx.insert(session)
            for setIndex in 0..<3 {
                ctx.insert(ExerciseLog(
                    date: start, setIndex: setIndex, weight: 100, reps: 5, rir: 2,
                    exercise: exercise, session: session
                ))
            }
        }
        try ctx.save()

        let bundle = try await DataExportService.makeExportAsync(context: ctx)
        XCTAssertEqual(bundle.totalRows, 1 /* profile */ + 1 /* plan */ + 1 /* day */ + 1 /* exercise */ + sessionCount + sessionCount * 3)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )
        XCTAssertEqual(result.errorRows, 0)
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), sessionCount)
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<ExerciseLog>()), sessionCount * 3)
    }

    /// Befund RS-03a: `UserDataWipe.deleteSharedUserData` darf GENAU die mit
    /// dem Replace-Import gemeinsamen Typen loeschen — `ExerciseTemplate`
    /// (System UND Custom) muss unberuehrt bleiben, weil Reset und
    /// Replace-Import dafuer bewusst unterschiedliche, separat behandelte
    /// Umfaenge haben (siehe `SettingsView.resetApp`/
    /// `DataImportService.wipeAllUserData`).
    ///
    /// Audit-Fund: `PeriodicCheckIn`/`MealEntry`/`MealItem` fehlten in dieser
    /// Liste — "App zuruecksetzen" liess Check-ins und den kompletten
    /// Ernaehrungs-Log unberuehrt zurueck, obwohl die UI Vollstaendigkeit
    /// verspricht. Ebenso `DailyMealPlan`/`PlannedMealAssignment` (Modul
    /// Export/Import/Backup): echte Nutzerdaten (Essensplaene), keine
    /// Seed-Daten — blieben nach Reset/Replace-Import als Datenleiche zurueck.
    func testUserDataWipeDeletesOnlyTheSharedScope() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        try seed(ctx)
        let systemTemplate = ExerciseTemplate(name: "Systemuebung", equipment: .barbell, primaryMuscle: .chest, isCustom: false)
        let customTemplate = ExerciseTemplate(name: "Eigene Uebung", equipment: .dumbbell, primaryMuscle: .chest, isCustom: true)
        ctx.insert(systemTemplate)
        ctx.insert(customTemplate)
        ctx.insert(PeriodicCheckIn(date: Date(timeIntervalSince1970: 1_750_000_000)))
        let meal = MealEntry(date: Date(timeIntervalSince1970: 1_750_000_000), mealType: .lunch)
        ctx.insert(meal)
        ctx.insert(MealItem(
            catalogID: nil, nameSnapshot: "Testgericht", quantity: 1, unit: .piece,
            nutrients: NutrientValues(kcal: 500, proteinG: 30, carbsG: 40, fatG: 15), meal: meal
        ))
        let plan = DailyMealPlan(date: Date(timeIntervalSince1970: 1_750_000_000))
        let assignment = PlannedMealAssignment(recipeID: "test-recipe", mealType: .lunch)
        ctx.insert(assignment)
        plan.assignments = [assignment]
        ctx.insert(plan)
        try ctx.save()

        try UserDataWipe.deleteSharedUserData(in: ctx)
        try ctx.save()

        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PersonalRecordEntry>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseLog>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<Exercise>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<TrainingDay>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<TrainingPlan>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WaterEntry>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<BodyMeasurement>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<Gear>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<UserBodyProfile>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PeriodicCheckIn>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<MealEntry>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<MealItem>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<DailyMealPlan>()), 0, "Audit-Fund: DailyMealPlan fehlte in deleteSharedUserData")
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PlannedMealAssignment>()), 0, "Audit-Fund: PlannedMealAssignment fehlte in deleteSharedUserData")
        // Der eigentliche Punkt des Tests: beide Templates ueberleben.
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseTemplate>()), 2)
    }

    /// Befund RS-02/"Restore nach Reset": eine VOR einem destruktiven Wipe
    /// erzeugte Sicherung (wie `BackupService.createBackupAsync(reason:
    /// .preReset)` sie vor `SettingsView.resetApp`s Loeschung anlegt) muss
    /// den kompletten Vor-Wipe-Zustand wiederherstellen koennen. Simuliert
    /// den Reset-Loeschumfang direkt (`UserDataWipe` + alle Templates, wie
    /// `resetApp` es tut) statt ueber die UI — die eigentliche
    /// Service-Garantie ("Backup vor Wipe ist vollstaendig restaurierbar")
    /// ist hier vollstaendig pruefbar, die SwiftUI-Orchestrierung selbst
    /// nicht (kein UI-Test-Target in diesem Repo).
    func testRestoreAfterResetLikeWipeRecoversFullState() async throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        try seed(ctx)

        // 1) "Vorab-Sicherung" — exakt das, was vor einem Reset passieren wuerde.
        let preResetBundle = try DataExportService.makeExport(context: ctx)

        // 2) Reset-Loeschumfang: gemeinsame Typen + ALLE ExerciseTemplates
        //    (anders als der Replace-Import, der nur Custom-Templates wischt —
        //    hier gibt es ohnehin keine, seed() legt keine an).
        try UserDataWipe.deleteSharedUserData(in: ctx)
        try UserDataWipe.deleteEach(of: ExerciseTemplate.self, in: ctx)
        try ctx.save()
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<UserBodyProfile>()), 0, "Wipe muss vorher wirklich leeren")

        // 3) Restore — wie `BackupListView.restore(_:)` es tut.
        let result = try await DataImportService.performImport(
            zipData: preResetBundle.data, context: ctx, strategy: .replace
        )
        XCTAssertEqual(result.errorRows, 0)

        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<UserBodyProfile>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<TrainingPlan>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseLog>()), 3, "2 Session-Logs + 1 Orphan-Log, siehe seed()")
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PersonalRecordEntry>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<Gear>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<BodyMeasurement>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WaterEntry>()), 1)
    }

    // MARK: - Settings-Epic Phase 6 (EXLIB-07/09): stabile Exercise-Referenz

    /// Kern-Regression des Audit-Befunds: Umbenennen einer eigenen Übung
    /// darf Verlaufs-Lookup nicht brechen. `exerciseTemplateID` (stabil)
    /// bleibt unveraendert; `exerciseNameSnapshot` (historischer Snapshot)
    /// bleibt bewusst auf dem ALTEN Namen stehen — der Test beweist explizit,
    /// dass ein Lookup rein über den aktuellen Namen die Historie verfehlen
    /// WUERDE, waehrend die ID sie weiterhin findet.
    func testExerciseTemplateIDResolvesHistoryAfterTemplateRename() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let template = ExerciseTemplate(name: "Kabelzug", equipment: .cable, primaryMuscle: .back, isCustom: true)
        ctx.insert(template)
        let exercise = Exercise(name: template.name, exerciseTemplateID: template.id, sets: 3)
        ctx.insert(exercise)
        let log = ExerciseLog(setIndex: 0, weight: 50, reps: 10, rir: 2, exercise: exercise)
        ctx.insert(log)
        try ctx.save()

        XCTAssertEqual(log.resolvedExerciseTemplateID, template.id)
        XCTAssertEqual(log.resolvedExerciseName, "Kabelzug")

        template.name = "Lat-Zug"
        try ctx.save()

        XCTAssertEqual(log.resolvedExerciseTemplateID, template.id, "Umbenennen darf die stabile Referenz nicht brechen")
        XCTAssertEqual(log.resolvedExerciseName, "Kabelzug", "Historischer Namens-Snapshot bleibt erhalten")
        XCTAssertNotEqual(
            log.resolvedExerciseName, template.name,
            "Beweis: ein Lookup NUR ueber den aktuellen Namen wuerde diesen Log nach dem Umbenennen verfehlen — die ID ist die einzig verlässliche Referenz"
        )
    }

    /// Löschen einer (Custom-)Vorlage darf Logs/PRs strukturell niemals
    /// mitlöschen — `exerciseTemplateID` ist ein reiner UUID-Scalar, kein
    /// `@Relationship`, genau damit es keine Delete-Rule gibt, die das
    /// erzwingen könnte.
    func testDeletingTemplateNeverCascadesToExerciseLogsOrPRs() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let template = ExerciseTemplate(name: "Face Pull", equipment: .cable, primaryMuscle: .shoulders, isCustom: true)
        ctx.insert(template)
        let exercise = Exercise(name: template.name, exerciseTemplateID: template.id, sets: 3)
        ctx.insert(exercise)
        let log = ExerciseLog(setIndex: 0, weight: 15, reps: 15, rir: 2, exercise: exercise)
        ctx.insert(log)
        let pr = PersonalRecordEntry(
            date: Date(), exerciseName: template.name, exerciseTemplateID: template.id,
            kindRaw: PersonalRecord.Kind.heaviestWeight.rawValue,
            value: 15, previousValue: 10, weightKg: 15, reps: 15
        )
        ctx.insert(pr)
        try ctx.save()

        // ID VOR dem Loeschen sichern — `template` nach `ctx.delete`+`save`
        // ist ein invalidiertes SwiftData-Objekt; jeder Property-Zugriff
        // danach (auch `template.id`) ist undefiniert/crasht.
        let templateID = template.id
        ctx.delete(template)
        try ctx.save()

        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseLog>()), 1, "Log darf durch das Vorlagen-Loeschen nicht verschwinden")
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PersonalRecordEntry>()), 1, "PR darf durch das Vorlagen-Loeschen nicht verschwinden")
        // Snapshot-Felder bleiben unveraendert — nur die Live-Vorlage ist weg.
        XCTAssertEqual(log.exerciseTemplateIDSnapshot, templateID)
        XCTAssertEqual(pr.exerciseTemplateID, templateID)
    }

    /// CSV-/Backup-Roundtrip (häufiger Fall): Export + Import in einen
    /// FRISCHEN Container — die stabile `ExerciseTemplate.id` wird 1:1
    /// wiederhergestellt, und `exercise_template_id` auf Exercise/PR löst
    /// nach dem Import korrekt auf die neu angelegte Vorlage auf.
    func testCustomExerciseTemplateIDSurvivesExportImportRoundtrip() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let template = ExerciseTemplate(name: "Meine Uebung", equipment: .dumbbell, primaryMuscle: .chest, isCustom: true)
        ctx.insert(template)
        let exercise = Exercise(name: template.name, exerciseTemplateID: template.id, sets: 3)
        ctx.insert(exercise)
        let log = ExerciseLog(setIndex: 0, weight: 20, reps: 12, rir: 2, exercise: exercise)
        ctx.insert(log)
        let pr = PersonalRecordEntry(
            date: Date(), exerciseName: template.name, exerciseTemplateID: template.id,
            kindRaw: PersonalRecord.Kind.heaviestWeight.rawValue,
            value: 20, previousValue: 15, weightKg: 20, reps: 12
        )
        ctx.insert(pr)
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let importedTemplates = try target.mainContext.fetch(FetchDescriptor<ExerciseTemplate>())
        guard let importedTemplate = importedTemplates.first(where: { $0.name == "Meine Uebung" }) else {
            return XCTFail("Custom-Vorlage fehlt nach dem Import")
        }
        XCTAssertEqual(importedTemplate.id, template.id, "Stabile ID muss 1:1 ueberleben (frischer Container, kein Dedup)")

        let importedExercises = try target.mainContext.fetch(FetchDescriptor<Exercise>())
        XCTAssertEqual(importedExercises.first?.exerciseTemplateID, importedTemplate.id)

        let importedPRs = try target.mainContext.fetch(FetchDescriptor<PersonalRecordEntry>())
        XCTAssertEqual(importedPRs.first?.exerciseTemplateID, importedTemplate.id)

        let importedLogs = try target.mainContext.fetch(FetchDescriptor<ExerciseLog>())
        XCTAssertEqual(importedLogs.first?.exerciseTemplateIDSnapshot, importedTemplate.id)
    }

    /// CSV-/Backup-Roundtrip (Dedup-Fall): der Zielcontainer hat bereits eine
    /// gleichnamige Custom-Vorlage MIT EIGENER ID (z.B. ein zweiter Import
    /// derselben ZIP, oder ein Merge zweier Geräte). Der Importer legt dann
    /// KEINE zweite Vorlage an, sondern verknuepft `exercise_template_id`
    /// auf die BEREITS VORHANDENE Vorlage — nicht auf die (jetzt verwaiste)
    /// ID aus der Export-Datei.
    func testCustomExerciseTemplateIDResolvesThroughDedupOnReimport() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let template = ExerciseTemplate(name: "Dedup-Uebung", equipment: .machine, primaryMuscle: .quads, isCustom: true)
        ctx.insert(template)
        let exercise = Exercise(name: template.name, exerciseTemplateID: template.id, sets: 3)
        ctx.insert(exercise)
        try ctx.save()
        let bundle = try DataExportService.makeExport(context: ctx)

        // Zielcontainer hat bereits eine gleichnamige Vorlage mit ANDERER ID.
        let target = try makeContainer()
        let existingTemplate = ExerciseTemplate(name: "Dedup-Uebung", equipment: .machine, primaryMuscle: .quads, isCustom: true)
        target.mainContext.insert(existingTemplate)
        try target.mainContext.save()
        XCTAssertNotEqual(existingTemplate.id, template.id)

        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<ExerciseTemplate>()), 1,
            "Dedup muss greifen — keine zweite gleichnamige Vorlage"
        )
        let importedExercises = try target.mainContext.fetch(FetchDescriptor<Exercise>())
        XCTAssertEqual(
            importedExercises.first?.exerciseTemplateID, existingTemplate.id,
            "Referenz muss auf die WIEDERVERWENDETE Vorlage zeigen, nicht auf die verwaiste Export-ID"
        )
    }

    // MARK: - Modul-14-Audit: implausible birth_date

    /// Bugfix (Audit): ein zukuenftiges `birth_date` parste bisher erfolgreich
    /// und ueberschrieb/erzeugte das Profil trotzdem — `UserBodyProfile.ageYears`
    /// wurde dann negativ (fliesst direkt in BMR/TDEE ein). Muss als Row-Error
    /// verworfen werden, kein Profil darf daraus entstehen.
    func testImportRejectsImplausibleFutureBirthDate() async throws {
        let source = try makeContainer()
        let futureBirthDate = try XCTUnwrap(Calendar.current.date(byAdding: .year, value: 5, to: Date()))
        let profile = UserBodyProfile(
            birthDate: futureBirthDate, heightCm: 180, profile: .male, environment: .gym
        )
        source.mainContext.insert(profile)
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "implausibles birth_date muss als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<UserBodyProfile>()), 0,
            "aus einer verworfenen Zeile darf kein Profil entstehen"
        )
    }

    // MARK: - Modul-14-Audit: implausible meal-item quantity

    /// Bugfix (Audit): eine negative `quantity` parste bisher erfolgreich und
    /// wurde unveraendert uebernommen — der Live-Logging-Pfad
    /// (`NutritionCalculations.nutrients`) verlangt `quantity > 0` und ist
    /// dafuer getestet. Muss als Row-Error verworfen werden, die Mahlzeit
    /// selbst (unabhaengige Zeile in meals.csv) bleibt davon unberuehrt.
    func testImportRejectsNonPositiveMealItemQuantity() async throws {
        let source = try makeContainer()
        let meal = MealEntry(date: Date(timeIntervalSince1970: 1_750_000_000), mealType: .snack)
        source.mainContext.insert(meal)
        let item = MealItem(
            catalogID: nil, nameSnapshot: "Verdorbene Zeile", quantity: -50, unit: .gram,
            nutrients: NutrientValues(kcal: 100, proteinG: 10, carbsG: 10, fatG: 5), meal: meal
        )
        source.mainContext.insert(item)
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "negative quantity muss als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<MealItem>()), 0,
            "aus einer verworfenen Zeile darf kein MealItem entstehen"
        )
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<MealEntry>()), 1,
            "die Mahlzeit selbst ist eine unabhaengige Zeile und muss trotzdem importiert werden"
        )
    }

    // MARK: - Modul-14-Audit: implausible PR values

    /// Bugfix (Audit): value/previous_value/weight_kg/reps parsen jede Zahl,
    /// auch negative — ein PR kann nie einen negativen Wert haben.
    /// `PRHistoryView.detailLine` zeigt diese Felder direkt an (z.B.
    /// "-50.00 kg × -3 = ..."). Muss als Row-Error verworfen werden.
    func testImportRejectsNegativePersonalRecordValues() async throws {
        let source = try makeContainer()
        let entry = PersonalRecordEntry(
            date: Date(timeIntervalSince1970: 1_750_000_000), exerciseName: "Kreuzheben",
            kindRaw: "bestSet", value: -100, previousValue: 95, weightKg: -50, reps: -3
        )
        source.mainContext.insert(entry)
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "negative PR-Werte muessen als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<PersonalRecordEntry>()), 0,
            "aus einer verworfenen Zeile darf kein PersonalRecordEntry entstehen"
        )
    }

    // MARK: - Audit: implausible workout session stats

    /// Bugfix (Audit): duration_minutes/exercise_count/total_sets/
    /// total_volume_kg parsten jede Zahl, auch negative — eine Session kann
    /// nie negative Kennzahlen haben. WorkoutHistoryView zeigt diese Felder
    /// direkt an. Muss als Row-Error verworfen werden.
    func testImportRejectsNegativeWorkoutSessionStats() async throws {
        let source = try makeContainer()
        let session = WorkoutSession(
            startTime: Date(timeIntervalSince1970: 1_750_000_000),
            endTime: Date(timeIntervalSince1970: 1_750_003_600),
            durationMinutes: -45,
            totalVolumeKg: -500
        )
        source.mainContext.insert(session)
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "negative Session-Kennzahlen muessen als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 0,
            "aus einer verworfenen Zeile darf keine WorkoutSession entstehen"
        )
    }

    /// Bugfix (Audit): sets/reps_min/reps_max/rest_seconds parsen jede Zahl,
    /// auch negative. Ein negatives `sets` liess `ExerciseCard` beim Oeffnen
    /// abstuerzen (`0..<content.sets` verletzt Swifts Range-Vorbedingung).
    /// Muss als Row-Error verworfen werden, analog zum PR-Fix oben.
    func testImportRejectsNegativeExerciseSets() async throws {
        let source = try makeContainer()
        let exercise = Exercise(name: "Back Squat", sets: -2)
        source.mainContext.insert(exercise)
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "negative sets muss als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<Exercise>()), 0,
            "aus einer verworfenen Zeile darf keine Exercise entstehen"
        )
    }

    func testImportRejectsNegativeExerciseLogValues() async throws {
        let source = try makeContainer()
        let log = ExerciseLog(
            date: Date(timeIntervalSince1970: 1_750_000_000), setIndex: 0,
            weight: -80, reps: -5, rir: 0
        )
        source.mainContext.insert(log)
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "negative Log-Werte muessen als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<ExerciseLog>()), 0,
            "aus einer verworfenen Zeile darf kein ExerciseLog entstehen"
        )
    }

    // MARK: - Audit: implausible measurement weight

    /// Bugfix (Audit): weight_kg parste jede Zahl, auch 0 oder negativ — der
    /// manuelle Eingabepfad (BodyDataEditorView) erzwingt `weight > 0`. Muss
    /// als Row-Error verworfen werden.
    func testImportRejectsNonPositiveMeasurementWeight() async throws {
        let source = try makeContainer()
        let measurement = BodyMeasurement(
            date: Date(timeIntervalSince1970: 1_750_000_000), ageYearsAtMeasurement: 30, weightKg: -5
        )
        source.mainContext.insert(measurement)
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "negatives weight_kg muss als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<BodyMeasurement>()), 0,
            "aus einer verworfenen Zeile darf kein BodyMeasurement entstehen"
        )
    }

    /// Bugfix (Audit): amount_ml parste jede Zahl, auch 0 oder negativ —
    /// analog zum bereits gefixten quantity>0-Guard bei MealItem. Muss als
    /// Row-Error verworfen werden.
    func testImportRejectsNonPositiveWaterAmount() async throws {
        let source = try makeContainer()
        source.mainContext.insert(WaterEntry(
            date: Date(timeIntervalSince1970: 1_750_000_000), amountMl: -2000
        ))
        try source.mainContext.save()
        let bundle = try DataExportService.makeExport(context: source.mainContext)

        let target = try makeContainer()
        let result = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        XCTAssertEqual(result.errorRows, 1, "negative amount_ml muss als Row-Error verworfen werden")
        XCTAssertEqual(
            try target.mainContext.fetchCount(FetchDescriptor<WaterEntry>()), 0,
            "aus einer verworfenen Zeile darf kein WaterEntry entstehen"
        )
    }

    // MARK: - Phase 5 (#312): Ziel-Pace + Coaching-Begruendung im Backup

    /// `Exercise.targetPaceMinutesPerKm` und `.coachingRationale` fehlten im Export. Nach einem
    /// Restore war die Pace weg — und weil sie im Tages-Fingerprint steckt, passte der Fingerprint
    /// des wiederhergestellten Tages nicht mehr zu seinem Stempel: "Neu rechnen" ueberspringt ihn
    /// als editiert. Der Test haelt deshalb beides fest: die Werte selbst UND die Fingerprint-
    /// Gleichheit nach dem Roundtrip.
    func testTargetPaceAndCoachingRationaleSurviveRoundtripWithoutBreakingTheFingerprint() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let plan = TrainingPlan(name: "Lauf-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Tempo", weekday: 3, type: .custom, plan: plan, generatorSequenceIndex: 1)
        ctx.insert(day)
        let run = Exercise(name: "Treadmill", sets: 1, day: day)
        run.isCardio = true
        run.targetDistanceKm = 8
        run.targetPaceMinutesPerKm = 5.3333
        run.coachingRationale = "Locker, mit Komma und\nZeilenumbruch"
        ctx.insert(run)
        day.generationFingerprint = day.currentContentFingerprint
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )

        let importedRun = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Treadmill" })
        XCTAssertEqual(importedRun.targetPaceMinutesPerKm, 5.3333)
        XCTAssertEqual(importedRun.coachingRationale, "Locker, mit Komma und\nZeilenumbruch")
        let importedDay = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<TrainingDay>()).first)
        XCTAssertEqual(importedDay.generationFingerprint, importedDay.currentContentFingerprint,
                       "ohne Pace im Backup passt der Stempel nicht mehr — \"Neu rechnen\" saehe den Tag als editiert")
    }

    /// Aeltere Backups kennen die beiden Spalten nicht — der Import muss sie als "nicht gesetzt" lesen.
    func testBackupWithoutPaceColumnsStillImportsWithNilPace() async throws {
        let source = try makeContainer()
        let ctx = source.mainContext
        let plan = TrainingPlan(name: "Alt-Plan", programType: "custom", isActive: true)
        ctx.insert(plan)
        let day = TrainingDay(name: "Push", weekday: 2, type: .push, plan: plan)
        ctx.insert(day)
        ctx.insert(Exercise(name: "Bench Press", sets: 3, day: day))
        try ctx.save()

        let bundle = try DataExportService.makeExport(context: ctx)
        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: bundle.data, context: target.mainContext, strategy: .appendOnly
        )
        let imported = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<Exercise>()).first)
        XCTAssertNil(imported.targetPaceMinutesPerKm)
        XCTAssertNil(imported.coachingRationale)
    }
}
#endif
