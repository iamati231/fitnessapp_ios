#if canImport(SwiftData)
import XCTest
import SwiftData
import ZIPFoundation
@testable import DeltiqData
import DeltiqCore

/// Audit 2026-12, Befunde S3-03, S3-05, S3-06, S8-05 und S2-03 am echten Import.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DataImportSafetyTests: XCTestCase {

    private struct SaveFailed: Error {}

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    /// Sicherung von Hand, z. B. wie eine ältere App-Version sie geschrieben hat.
    private func makeZip(_ csvFiles: [(String, String)], declaring declared: [String]? = nil) throws -> Data {
        var meta = #"{"formatVersion":"1.0.0","exportedAt":"2026-11-28T00:00:00Z","appVersion":"1.0""#
        if let declared {
            let names = declared.map { "\"\($0)\"" }.joined(separator: ",")
            meta += ",\"files\":[\(names)]"
        }
        meta += "}"
        let archive = try Archive(accessMode: .create)
        for (name, text) in [("meta.json", meta)] + csvFiles {
            let data = Data(text.utf8)
            try archive.addEntry(
                with: name, type: .file,
                uncompressedSize: Int64(data.count), compressionMethod: .deflate,
                provider: { position, size in
                    data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
                }
            )
        }
        return try XCTUnwrap(archive.data)
    }

    private func waterAmounts(_ context: ModelContext) throws -> [Int] {
        try context.fetch(FetchDescriptor<WaterEntry>()).map(\.amountMl).sorted()
    }

    // MARK: S3-05

    func testFailedReplaceImportKeepsTheExistingData() async throws {
        let source = try makeContainer()
        source.mainContext.insert(WaterEntry(amountMl: 500))
        try source.mainContext.save()
        let zip = try DataExportService.makeExport(context: source.mainContext).data

        let target = try makeContainer()
        let context = target.mainContext
        context.insert(WaterEntry(amountMl: 123))
        try context.save()

        var wipeWasPending = false
        DataImportService.saveOverrideForTesting = { pending in
            wipeWasPending = pending.deletedModelsArray.contains { $0 is WaterEntry }
            throw SaveFailed()
        }
        defer { DataImportService.saveOverrideForTesting = nil }

        do {
            _ = try await DataImportService.performImport(zipData: zip, context: context, strategy: .replace)
            XCTFail("der Import muss den Speicherfehler weiterreichen")
        } catch is SaveFailed {}

        XCTAssertTrue(wipeWasPending, "Kontrolle: beim Fehlschlag standen die Löschungen aus")
        XCTAssertFalse(context.hasChanges)
        try context.save()
        XCTAssertEqual(try waterAmounts(ModelContext(target)), [123])
    }

    // MARK: DA-11

    func testTheSameTableTwiceIsRefused() throws {
        let zip = try makeZip([
            ("a/water_log.csv", "id,date,amount_ml\r\nW,2026-11-28T08:00:00.000Z,500\r\n"),
            ("b/water_log.csv", "id,date,amount_ml\r\nX,2026-11-28T09:00:00.000Z,300\r\n"),
        ])

        XCTAssertThrowsError(try DataImportService.preview(zipData: zip)) { error in
            guard let importError = error as? DataImportService.ImportError,
                  case .duplicateFile(let name) = importError else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(name, "water_log.csv")
        }
    }

    // MARK: S3-06

    func testSecondImportIsRejectedAndTouchesNothing() async throws {
        let target = try makeContainer()
        let context = target.mainContext
        context.insert(WaterEntry(amountMl: 123)) // noch nicht gespeichert
        context.autosaveEnabled = false // nur der Import selbst koennte jetzt speichern
        let zip = try makeZip([("water_log.csv", "id,date,amount_ml\r\nW,2026-11-28T08:00:00.000Z,500\r\n")])

        DataImportService.isImporting = true
        defer { DataImportService.isImporting = false }

        do {
            _ = try await DataImportService.performImport(zipData: zip, context: context, strategy: .replace)
            XCTFail("ein zweiter Lauf muss abgewiesen werden")
        } catch DataImportService.ImportError.alreadyRunning {}

        XCTAssertTrue(context.hasChanges)
        XCTAssertEqual(try waterAmounts(context), [123])
    }

    // MARK: S8-05

    func testOlderExportKeepsProfileValuesItHasNoColumnsFor() async throws {
        let target = try makeContainer()
        let context = target.mainContext
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 500_000_000), heightCm: 180,
            profile: .female, goalWeightKg: 70, environment: .homeGym)
        profile.firstName = "Test"
        profile.weeklyWorkoutGoal = 4
        profile.dailyCalorieGoalKcal = 2200
        profile.equipmentAvailableItemsRaw = ["dumbbell"]
        profile.baselineDate = Date(timeIntervalSince1970: 1_750_000_000)
        context.insert(profile)
        try context.save()

        let zip = try makeZip([(
            "profile.csv",
            "id,birth_date,height_cm,profile,environment,weekly_workout_goal\r\n"
                + "P,1990-01-01T00:00:00.000Z,172,male,gym,2\r\n"
        )])
        _ = try await DataImportService.performImport(zipData: zip, context: context, strategy: .appendOnly)

        let updated = try XCTUnwrap(context.fetch(FetchDescriptor<UserBodyProfile>()).first)
        XCTAssertEqual(updated.heightCm, 172)
        XCTAssertEqual(updated.weeklyWorkoutGoal, 2, "vorhandene Spalte wird übernommen")
        XCTAssertEqual(updated.firstName, "Test")
        XCTAssertEqual(updated.goalWeightKg, 70)
        XCTAssertEqual(updated.dailyCalorieGoalKcal, 2200)
        XCTAssertEqual(updated.equipmentAvailableItemsRaw, ["dumbbell"])
        XCTAssertEqual(updated.baselineDate, Date(timeIntervalSince1970: 1_750_000_000))
    }

    // MARK: S2-03

    func testReimportAfterRenameDoesNotCreateASecondTemplateWithTheSameID() async throws {
        let target = try makeContainer()
        let context = target.mainContext
        let template = ExerciseTemplate(
            name: "Eigene Kniebeuge", equipment: .barbell, primaryMuscle: .quads, isCustom: true)
        context.insert(template)
        try context.save()
        let zip = try DataExportService.makeExport(context: context).data
        template.name = "Umbenannte Kniebeuge"
        try context.save()

        _ = try await DataImportService.performImport(zipData: zip, context: context, strategy: .appendOnly)

        let templates = try context.fetch(FetchDescriptor<ExerciseTemplate>())
        XCTAssertEqual(templates.map(\.name), ["Umbenannte Kniebeuge"])
    }

    /// Ein Bestand, den der alte Import schon verdoppelt hatte, behält beim
    /// Wiederherstellen beide Übungen, die zweite mit eigener ID.
    func testRestoreKeepsBothExercisesThatShareATemplateID() async throws {
        let source = try makeContainer()
        let first = ExerciseTemplate(
            name: "Alte Kniebeuge", equipment: .barbell, primaryMuscle: .quads, isCustom: true)
        let second = ExerciseTemplate(
            id: first.id, name: "Neue Kniebeuge", equipment: .barbell, primaryMuscle: .quads, isCustom: true)
        source.mainContext.insert(first)
        source.mainContext.insert(second)
        try source.mainContext.save()
        let zip = try DataExportService.makeExport(context: source.mainContext).data

        let target = try makeContainer()
        _ = try await DataImportService.performImport(
            zipData: zip, context: target.mainContext, strategy: .replace)

        let restored = try target.mainContext.fetch(FetchDescriptor<ExerciseTemplate>())
        XCTAssertEqual(restored.map(\.name).sorted(), ["Alte Kniebeuge", "Neue Kniebeuge"])
        XCTAssertEqual(Set(restored.map(\.id)).count, 2)
    }

    /// Anfügen in einen Bestand, der die erste Übung schon unter eigener ID hat:
    /// Verweise auf die ID aus der Datei bleiben bei der Übung, die sie bekommt,
    /// egal in welcher Reihenfolge die Zeilen stehen.
    func testReferencesFollowTheTemplateThatReceivesASharedID() async throws {
        let sharedID = UUID()
        let header = "id,template_id,name,equipment,primary_muscle,difficulty_level,recovery_class\r\n"
        let old = "A,\(sharedID.uuidString),Alte Kniebeuge,barbell,quads,beginner,low\r\n"
        let new = "B,\(sharedID.uuidString),Neue Kniebeuge,barbell,quads,beginner,low\r\n"
        for rows in [old + new, new + old] {
            let target = try makeContainer()
            target.mainContext.insert(ExerciseTemplate(
                name: "Alte Kniebeuge", equipment: .barbell, primaryMuscle: .quads, isCustom: true))
            try target.mainContext.save()
            let zip = try makeZip([
                ("custom_exercises.csv", header + rows),
                ("personal_records.csv",
                 "date_utc,exercise_name,kind,exercise_template_id\r\n"
                    + "2026-11-28T08:00:00.000Z,Neue Kniebeuge,heaviestWeight,\(sharedID.uuidString)\r\n"),
            ])
            _ = try await DataImportService.performImport(
                zipData: zip, context: target.mainContext, strategy: .appendOnly)

            let received = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<ExerciseTemplate>())
                .first { $0.name == "Neue Kniebeuge" })
            let record = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<PersonalRecordEntry>()).first)
            XCTAssertEqual(received.id, sharedID)
            XCTAssertEqual(record.exerciseTemplateID, sharedID)
        }
    }

    /// Hält der Bestand die geteilte ID schon, bleibt er ihr Inhaber, und die
    /// zweite Übung aus der Datei kommt trotzdem an.
    func testAppendKeepsTheSiblingOfAnExerciseThatAlreadyHoldsTheSharedID() async throws {
        let sharedID = UUID()
        let header = "id,template_id,name,equipment,primary_muscle,difficulty_level,recovery_class\r\n"
        let old = "A,\(sharedID.uuidString),Alte Kniebeuge,barbell,quads,beginner,low\r\n"
        let new = "B,\(sharedID.uuidString),Neue Kniebeuge,barbell,quads,beginner,low\r\n"
        for rows in [old + new, new + old] {
            let target = try makeContainer()
            target.mainContext.insert(ExerciseTemplate(
                id: sharedID, name: "Alte Kniebeuge", equipment: .barbell, primaryMuscle: .quads, isCustom: true))
            try target.mainContext.save()
            let zip = try makeZip([
                ("custom_exercises.csv", header + rows),
                ("personal_records.csv",
                 "date_utc,exercise_name,kind,exercise_template_id\r\n"
                    + "2026-11-28T08:00:00.000Z,Alte Kniebeuge,heaviestWeight,\(sharedID.uuidString)\r\n"),
            ])
            _ = try await DataImportService.performImport(
                zipData: zip, context: target.mainContext, strategy: .appendOnly)

            let all = try target.mainContext.fetch(FetchDescriptor<ExerciseTemplate>())
            XCTAssertEqual(all.map(\.name).sorted(), ["Alte Kniebeuge", "Neue Kniebeuge"])
            XCTAssertEqual(all.first { $0.name == "Alte Kniebeuge" }?.id, sharedID)
            XCTAssertNotEqual(all.first { $0.name == "Neue Kniebeuge" }?.id, sharedID)
            let record = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<PersonalRecordEntry>()).first)
            XCTAssertEqual(record.exerciseTemplateID, sharedID)
        }
    }

    // MARK: S3-03

    /// Ein Backup darf keine Verweise setzen, die die App nicht selbst erzeugt:
    /// beim Löschen der Übung würde sonst außerhalb des Medienordners gelöscht.
    func testImportIgnoresForeignMediaReferences() async throws {
        let target = try makeContainer()
        let zip = try makeZip([(
            "custom_exercises.csv",
            "id,name,equipment,primary_muscle,difficulty_level,recovery_class,"
                + "custom_media_filename,custom_youtube_url\r\n"
                + "A,Fremde Übung,dumbbell,chest,beginner,low,../x.mp4,https://example.org/shorts/a\r\n"
        )])
        _ = try await DataImportService.performImport(
            zipData: zip, context: target.mainContext, strategy: .appendOnly)

        let imported = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<ExerciseTemplate>()).first)
        XCTAssertNil(imported.customMediaFilename)
        XCTAssertNil(imported.customYouTubeURL)
    }

    func testCustomExerciseMediaSurvivesReplaceImport() async throws {
        let target = try makeContainer()
        let context = target.mainContext
        let template = ExerciseTemplate(
            name: "Eigene Übung", equipment: .dumbbell, primaryMuscle: .chest, isCustom: true)
        let filename = "\(UUID().uuidString).mp4"
        template.customMediaFilename = filename
        template.customYouTubeURL = "https://youtube.com/shorts/abc"
        context.insert(template)
        try context.save()
        let zip = try DataExportService.makeExport(context: context).data

        _ = try await DataImportService.performImport(zipData: zip, context: context, strategy: .replace)

        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<ExerciseTemplate>()).first)
        XCTAssertEqual(restored.customMediaFilename, filename)
        XCTAssertEqual(restored.customYouTubeURL, "https://youtube.com/shorts/abc")
    }

    // MARK: Review DA-03 - Zahlen aus einer bearbeiteten Datei

    func testAbsurdNumbersAreRejectedInsteadOfCrashing() async throws {
        let target = try makeContainer()
        let zip = try makeZip([(
            "measurements.csv",
            "id,date_utc,weight_kg\r\n"
                + "A,2026-11-28T08:00:00.000Z,inf\r\n"
                + "B,2026-11-29T08:00:00.000Z,1e30\r\n"
                + "C,2026-11-30T08:00:00.000Z,80\r\n"
        )])

        let result = try await DataImportService.performImport(
            zipData: zip, context: target.mainContext, strategy: .appendOnly)

        XCTAssertEqual(result.errorRows, 2)
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<BodyMeasurement>()).map(\.weightKg), [80])
    }

    // MARK: Review DA-02 - "Ersetzen" nur mit vollstaendiger Sicherung

    private let waterRow = "id,date,amount_ml\r\nW,2026-11-28T08:00:00.000Z,500\r\n"

    func testReplaceWithAMissingListedFileChangesNothing() async throws {
        let target = try makeContainer()
        let context = target.mainContext
        context.insert(WaterEntry(amountMl: 123))
        try context.save()
        let zip = try makeZip([("water_log.csv", waterRow)], declaring: ["water_log.csv", "workouts.csv"])

        do {
            _ = try await DataImportService.performImport(zipData: zip, context: context, strategy: .replace)
            XCTFail("eine unvollstaendige Sicherung darf nichts ersetzen")
        } catch DataImportService.ImportError.incompleteArchive(let names) {
            XCTAssertEqual(names, ["workouts.csv"])
        }

        XCTAssertEqual(try waterAmounts(ModelContext(target)), [123])
    }

    func testReplaceThatWouldLoseTheProfileChangesNothing() async throws {
        let target = try makeContainer()
        let context = target.mainContext
        context.insert(UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 172, profile: .male))
        context.insert(WaterEntry(amountMl: 123))
        try context.save()
        let zip = try makeZip([
            ("profile.csv", "id,birth_date,height_cm,profile,environment\r\nP,1990-01-01T00:00:00.000Z,500,male,gym\r\n"),
            ("water_log.csv", waterRow)
        ])

        do {
            _ = try await DataImportService.performImport(zipData: zip, context: context, strategy: .replace)
            XCTFail("ohne gueltiges Profil darf nichts ersetzt werden")
        } catch DataImportService.ImportError.rejectedProfile {}

        let fresh = ModelContext(target)
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<UserBodyProfile>()).map(\.heightCm), [172])
        XCTAssertEqual(try waterAmounts(fresh), [123])
    }

    // MARK: Review DA-01 - Katalog-IDs sind je Installation andere

    func testRestoreReconnectsCatalogExercisesToTheIDsOfThisInstall() async throws {
        let source = try makeContainer()
        // Der Katalogname: alte Namen schreibt der Import selbst um.
        let oldSquat = ExerciseTemplate(name: "Back Squat", equipment: .barbell, primaryMuscle: .quads)
        source.mainContext.insert(oldSquat)
        let log = ExerciseLog(setIndex: 0, weight: 100, reps: 5, rir: 2)
        log.exerciseNameSnapshot = "Back Squat"
        log.exerciseTemplateIDSnapshot = oldSquat.id
        source.mainContext.insert(log)
        try source.mainContext.save()
        let zip = try DataExportService.makeExport(context: source.mainContext).data

        let target = try makeContainer()
        let newSquat = ExerciseTemplate(name: "Back Squat", equipment: .barbell, primaryMuscle: .quads)
        target.mainContext.insert(newSquat)
        try target.mainContext.save()

        _ = try await DataImportService.performImport(
            zipData: zip, context: target.mainContext, strategy: .replace)

        let restored = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<ExerciseLog>()).first)
        XCTAssertEqual(restored.exerciseTemplateIDSnapshot, newSquat.id)
    }

    func testOpenWorkoutKeepsItsRowsWhenTheCatalogIDsChange() async throws {
        let source = try makeContainer()
        let context = source.mainContext
        let oldSquat = ExerciseTemplate(name: "Back Squat", equipment: .barbell, primaryMuscle: .quads)
        context.insert(oldSquat)
        let plan = TrainingPlan(name: "Beine", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Beine", weekday: 2, type: .legs, plan: plan)
        context.insert(day)
        context.insert(Exercise(
            name: "Back Squat", exerciseTemplateID: oldSquat.id, sets: 3, orderIndex: 0, day: day))
        let session = WorkoutSession(startTime: Date(), endTime: Date(), isCompleted: false, day: day)
        context.insert(session)
        try context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: session, in: context))
        let zip = try DataExportService.makeExport(context: context).data

        let target = try makeContainer()
        let newSquat = ExerciseTemplate(name: "Back Squat", equipment: .barbell, primaryMuscle: .quads)
        target.mainContext.insert(newSquat)
        try target.mainContext.save()

        _ = try await DataImportService.performImport(
            zipData: zip, context: target.mainContext, strategy: .replace)

        let restored = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        let restoredDay = try XCTUnwrap(restored.day)
        guard case .available(let snapshot) = restored.contentSnapshotState else {
            return XCTFail("der gespeicherte Stand muss lesbar bleiben")
        }
        let rows = SessionContentResolver.resolve(
            snapshot: snapshot,
            liveExercises: SessionContentResolver.liveExercises(for: restoredDay, snapshot: snapshot))
        XCTAssertEqual(rows.first?.exercise?.exerciseTemplateID, newSquat.id)
    }
}
#endif
