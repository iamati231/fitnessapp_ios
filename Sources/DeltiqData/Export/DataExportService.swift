// Sammelt alle User-Daten aus der SwiftData-Datenbank, serialisiert sie in
// eine Reihe RFC-4180-CSV-Files und packt sie in ein ZIP-Archiv, das die
// UI anschließend per Share-Sheet/UIDocumentPicker rausgibt.
//
// **Scope** (Akzeptanzkriterien aus dem Ticket):
//   - profile.csv         — UserBodyProfile (1 row)
//   - measurements.csv    — BodyMeasurement
//   - water_log.csv       — WaterEntry
//   - workouts.csv        — WorkoutSession (mit dayName-Snapshot + gear_id FK)
//   - workout_sets.csv    — ExerciseLog (mit session_id + exercise_id FK + Snapshots)
//   - plans.csv           — TrainingPlan
//   - plan_days.csv       — TrainingDay (mit plan_id FK)
//   - plan_exercises.csv  — Exercise (mit day_id FK)
//   - personal_records.csv — PersonalRecordEntry (mit session_id FK)
//   - gear.csv            — Gear
//   - custom_exercises.csv — ExerciseTemplate where isCustom == true
//   - daily_meal_plans.csv — DailyMealPlan
//   - planned_meal_assignments.csv — PlannedMealAssignment (mit plan_id FK)
//   - meta.json           — formatVersion + exportedAt + appVersion
//
// **ID-Strategie**: SwiftData PersistentIdentifier ist nicht stable über
// App-Reinstalls; deshalb generieren wir pro Export-Lauf für jedes Objekt
// eine frische UUID und mappen alle Cross-CSV-FKs darüber. Beim Phase-2
// Importer wird die UUID neu auf SwiftData-IDs aufgelöst.
//
// **Was NICHT exportiert wird**: ExerciseTemplate-Library (System-Daten,
// kommt aus ExerciseLibraryData.swift), CoachingMessage-Cache,
// derived Forecasts/Trends (DSGVO Art. 20 erfordert nur "bereitgestellte"
// und beobachtete Daten — interne Scores sind ableitbar).

#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore
import ZIPFoundation

/// Snapshot mit ZIP-Bytes + Filename — die UI weiß sonst nichts vom Inhalt.
public struct DataExportBundle: Sendable {
    public let data: Data
    public let suggestedFilename: String
    public let totalRows: Int
}

/// Stateless service. Wird vom UI mit dem aktiven ModelContext aufgerufen
/// und produziert eine `DataExportBundle`. Wirft, wenn das ZIP-Archiv nicht
/// gebaut werden kann (Disk-Full, ZIPFoundation-Fehler etc.).
public enum DataExportService {

    /// Format-Version dieses CSV-Schemas. Bei breaking changes hochzählen
    /// und im Importer (Phase 2) explizit branchen. Patch-Bumps (1.0.x) für
    /// additiv-rückwärtskompatible Feldergänzungen.
    public static let formatVersion = "1.0.0"

    /// Hauptentry — sammelt alles, baut das ZIP, gibt es zurück. Komplett
    /// synchron auf dem Actor von `context` (auch die ZIP-Kompression) — fuer
    /// den automatischen Hintergrund-Backup-Lauf (`BackupService.
    /// runAutomaticBackupIfDue`, beim App→Background-Wechsel) ist das
    /// gewollt: dort konkurriert nichts mit dem Main-Thread um Aufmerksamkeit,
    /// ein kurzer synchroner Schreibvorgang ist unkritisch. Fuer
    /// User-initiierte Export-/Backup-Taps siehe `makeExportAsync` unten.
    public static func makeExport(context: ModelContext, appVersion: String = "—") throws -> DataExportBundle {
        let snapshot = try makeFilesSnapshot(context: context)
        return try buildBundle(from: snapshot, appVersion: appVersion)
    }

    /// Derselbe Export, aber mit der
    /// ZIP-Kompression off-Main — fuer UI-Aufrufe (Settings-Export,
    /// "Jetzt sichern", Vorab-Sicherung vor Import/Reset), bei denen der
    /// Main-Thread waehrend des Exports responsiv bleiben soll.
    ///
    /// **Warum nur die ZIP-Kompression wandert:** Fetch + CSV-Bau muessen auf
    /// dem Actor von `context` bleiben — `ModelContext` ist nicht `Sendable`,
    /// lebende SwiftData-Objekte duerfen den Actor nicht verlassen (`id(_:)`
    /// braucht ausserdem die lebenden Objekt-Referenzen fuer die FK-Map). Das
    /// ist zugleich der schnelle Teil: Property-Lesezugriffe + String-
    /// Formatierung sind O(n) ueber die gefetchten Zeilen, aber kein I/O und
    /// keine Kompression. Die eigentliche DEFLATE-Kompression (der
    /// dominante Kostenfaktor bei grosser Historie, siehe Teil 5 der
    /// Vorgabe) laeuft auf den bereits fertigen, Sendable CSV-/JSON-Bytes in
    /// einem `Task.detached` — dort steckt kein `ModelContext` und kein
    /// lebendes SwiftData-Objekt mehr drin.
    @MainActor
    public static func makeExportAsync(context: ModelContext, appVersion: String = "—") async throws -> DataExportBundle {
        let snapshot = try makeFilesSnapshot(context: context)
        return try await Task.detached {
            try buildBundle(from: snapshot, appVersion: appVersion)
        }.value
    }

    /// Sendable Zwischenstand nach dem Fetch: fertige CSV-Bytes pro Datei +
    /// Gesamt-Zeilenzahl. Ab hier ist kein SwiftData-Zugriff mehr noetig.
    private struct FilesSnapshot: Sendable {
        let files: [(name: String, data: Data)]
        let totalRows: Int
    }

    /// Fetch + CSV-Bau — der Teil, der zwingend auf dem Actor von `context`
    /// laufen muss.
    private static func makeFilesSnapshot(context: ModelContext) throws -> FilesSnapshot {
        // 1) ID-Map. Für jedes SwiftData-Objekt erzeugen wir eine UUID, die
        //    durch alle CSVs hindurch stabil bleibt. Cross-File-Referenzen
        //    nutzen diese UUIDs als FKs. ObjectIdentifier ist innerhalb
        //    eines App-Laufs stabil und Hashable — passt.
        //
        // Hinweis zur Closure-Signatur: kein `for:`-Label, weil die Funktion
        // unten an die Builder als `(AnyObject) -> String`-Closure
        // weitergereicht wird. Closures verlieren ihre Argument-Labels in
        // Swift — der Build kracht sonst mit "extraneous argument label".
        var idMap: [ObjectIdentifier: String] = [:]
        func id(_ object: AnyObject) -> String {
            let oid = ObjectIdentifier(object)
            if let existing = idMap[oid] { return existing }
            let new = UUID().uuidString
            idMap[oid] = new
            return new
        }

        // 2) Fetches. Eine fetch-Phase pro Modell. Reihenfolge: erst die
        //    Roots (Profile/Plan/Gear), dann die abhängigen Children. Das
        //    sorgt dafür, dass die FK-Lookups beim Schreiben bereits eine
        //    UUID im idMap finden.
        let profiles    = try context.fetch(FetchDescriptor<UserBodyProfile>())
        let plans       = try context.fetch(FetchDescriptor<TrainingPlan>())
        let days        = try context.fetch(FetchDescriptor<TrainingDay>())
        let exercises   = try context.fetch(FetchDescriptor<Exercise>())
        let gears       = try context.fetch(FetchDescriptor<Gear>())
        let sessions    = try context.fetch(FetchDescriptor<WorkoutSession>())
        let logs        = try context.fetch(FetchDescriptor<ExerciseLog>())
        let prs         = try context.fetch(FetchDescriptor<PersonalRecordEntry>())
        let measurements = try context.fetch(FetchDescriptor<BodyMeasurement>())
        let waters      = try context.fetch(FetchDescriptor<WaterEntry>())
        let checkIns    = try context.fetch(FetchDescriptor<PeriodicCheckIn>())
        let meals       = try context.fetch(FetchDescriptor<MealEntry>())
        let mealItems   = try context.fetch(FetchDescriptor<MealItem>())
        let dailyMealPlans = try context.fetch(FetchDescriptor<DailyMealPlan>())
        let plannedMealAssignments = try context.fetch(FetchDescriptor<PlannedMealAssignment>())
        // Online-Food-Lookup: nur online importierte/manuell angelegte
        // Katalogeintraege exportieren, niemals die ~100 geseedeten (die
        // kommen beim Import ohnehin wieder aus FoodCatalogSeeder).
        let customFoodCatalogEntries = try context.fetch(FetchDescriptor<FoodCatalogEntry>())
            .filter { $0.source != .seeded }
        // Custom-Exercises: alle ExerciseTemplates mit isCustom=true. Die System-
        // Library wird vom App-Bundle bei jedem Start neu seedet, exportieren wir
        // nicht.
        let allTemplates = try context.fetch(FetchDescriptor<ExerciseTemplate>())
        let customExercises = allTemplates.filter { $0.isCustom }

        var files: [(name: String, data: Data)] = []

        files.append(("profile.csv",          buildProfile(profiles, id: id)))
        files.append(("measurements.csv",     buildMeasurements(measurements, id: id)))
        files.append(("water_log.csv",        buildWaterLog(waters, id: id)))
        files.append(("periodic_checkins.csv", buildPeriodicCheckIns(checkIns, id: id)))
        files.append(("meals.csv",            buildMeals(meals, id: id)))
        files.append(("meal_items.csv",       buildMealItems(mealItems, id: id)))
        files.append(("daily_meal_plans.csv", buildDailyMealPlans(dailyMealPlans, id: id)))
        files.append(("planned_meal_assignments.csv", buildPlannedMealAssignments(plannedMealAssignments, id: id)))
        files.append(("custom_food_catalog.csv", buildCustomFoodCatalog(customFoodCatalogEntries)))
        files.append(("plans.csv",            buildPlans(plans, id: id)))
        files.append(("plan_days.csv",        buildDays(days, id: id)))
        files.append(("plan_exercises.csv",   buildExercises(exercises, id: id)))
        files.append(("workouts.csv",         buildWorkouts(sessions, id: id)))
        files.append(("workout_sets.csv",     buildLogs(logs, id: id)))
        files.append(("personal_records.csv", buildPRs(prs, id: id)))
        files.append(("gear.csv",             buildGear(gears, id: id)))
        files.append(("custom_exercises.csv", buildCustomExercises(customExercises, id: id)))
        // App-Einstellungen (Reminder, kg/lbs, Theme, Timer, ...) —
        // Whitelist-basiert aus UserDefaults, siehe SettingsPortability.
        files.append(("settings.csv",         buildSettings()))

        let totalsPart1 = profiles.count + measurements.count + waters.count
        let totalsPart2 = checkIns.count + meals.count + mealItems.count
        let totalsPart3 = dailyMealPlans.count + plannedMealAssignments.count
        let totalsPart4 = plans.count + days.count + exercises.count
        let totalsPart5 = sessions.count + logs.count + prs.count
        let totalsPart6 = gears.count + customExercises.count + customFoodCatalogEntries.count
        let totalRows = totalsPart1 + totalsPart2 + totalsPart3 + totalsPart4 + totalsPart5 + totalsPart6

        return FilesSnapshot(files: files, totalRows: totalRows)
    }

    /// meta.json + ZIP-Erstellung — reine Byte-Arbeit auf dem bereits
    /// fertigen `FilesSnapshot`, kein SwiftData-Zugriff mehr.
    private static func buildBundle(from snapshot: FilesSnapshot, appVersion: String) throws -> DataExportBundle {
        var files = snapshot.files

        // meta.json bewusst NEBEN den CSVs (kein _meta in CSV — sauberere
        // Trennung Schema-Metadata vs. Daten).
        let meta = MetaPayload(
            formatVersion: Self.formatVersion,
            exportedAt: CSVWriter.iso8601(Date()),
            appVersion: appVersion,
            files: files.map { $0.name }
        )
        let metaData = try JSONEncoder.prettyEncoder.encode(meta)
        files.append(("meta.json", metaData))

        // ZIP-Erstellung via ZIPFoundation. In-memory Archive: kein
        // temporäres Disk-File, weniger Cleanup-Pflicht, schneller.
        //
        // Throwing-Variante des Init (ZIPFoundation 0.9.x bietet die
        // failable Variante deprecated, die throwing-Variante als neu
        // empfohlen). do/catch wrappt den ZIP-internen Error in unseren
        // sprechenden ExportError.zipCreationFailed.
        let archive: Archive
        do {
            archive = try Archive(accessMode: .create)
        } catch {
            throw ExportError.zipCreationFailed
        }

        for entry in files {
            try archive.addEntry(
                with: entry.name,
                type: .file,
                uncompressedSize: Int64(entry.data.count),
                compressionMethod: .deflate,
                provider: { position, size in
                    let start = Int(position)
                    let end = min(start + size, entry.data.count)
                    return entry.data.subdata(in: start..<end)
                }
            )
        }
        guard let zipData = archive.data else {
            throw ExportError.zipCreationFailed
        }

        // Filename. ISO-Datum + Stunde, damit zwei Exporte am selben Tag
        // unterscheidbar bleiben. Slashes verboten in Files-App.
        let filename = "deltiq-export-\(Self.filenameStamp(Date())).zip"

        return DataExportBundle(
            data: zipData,
            suggestedFilename: filename,
            totalRows: snapshot.totalRows
        )
    }

    // MARK: - Filename helper

    private static let filenameFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static func filenameStamp(_ date: Date) -> String {
        filenameFormatter.string(from: date)
    }

    // MARK: - Errors

    public enum ExportError: Error, LocalizedError {
        case zipCreationFailed

        public var errorDescription: String? {
            switch self {
            case .zipCreationFailed: return "Konnte ZIP-Archiv nicht erstellen."
            }
        }
    }

    // MARK: - Meta payload

    private struct MetaPayload: Encodable {
        let formatVersion: String
        let exportedAt: String
        let appVersion: String
        let files: [String]
    }

    // MARK: - CSV builders

    private static func buildProfile(
        _ profiles: [UserBodyProfile],
        id: (AnyObject) -> String
    ) -> Data {
        // weekly_workout_goal als additive Spalte — ältere Importer
        // lesen Spalten per Name und ignorieren Unbekanntes, ältere ZIPs
        // ohne die Spalte fallen beim Import auf Default 1. Kein
        // formatVersion-Bump nötig (additiv-rückwärtskompatibel).
        let headers: [String] = [
            "id", "birth_date", "height_cm", "profile", "goal_weight_kg",
            "environment", "first_name", "coaching_tone", "training_goal",
            "equipment_preferences", "dashboard_widgets", "hero_metric_slots",
            "weekly_workout_goal",
            "experience_track",
            // Start-Check-Epic: 18 weitere additive Spalten fuer den
            // optionalen Baseline-Check. Gleiches Prinzip — jedes Feld ist
            // unabhaengig optional, ein aelterer Import liefert ueberall nil
            // (= "noch nicht durchgefuehrt").
            "baseline_date", "baseline_source", "baseline_safety_status", "baseline_version",
            "baseline_push_up_variant", "baseline_push_up_clean_reps",
            "baseline_chair_squat_clean_reps", "baseline_chair_squat_duration_seconds",
            "baseline_pull_variant", "baseline_pull_clean_reps", "baseline_pull_load_kg", "baseline_pull_rir",
            "baseline_plank_seconds", "baseline_cardio_answer",
            "baseline_push_self_assessment", "baseline_legs_self_assessment", "baseline_pull_self_assessment",
            "baseline_desired_first_week_intensity",
            // Drei weitere additive Spalten
            // fuer die dreiwertige Equipment-Erfassung — aeltere Importer
            // ignorieren sie, aeltere ZIPs liefern beim Import ueberall ""
            // (= alles unbekannt, siehe `UserBodyProfile.equipmentProfile`).
            "equipment_available_items", "equipment_unavailable_items", "equipment_item_counts",
            // Vierte additive Spalte, gleiches
            // Prinzip — aeltere Importer ignorieren sie, aeltere ZIPs liefern
            // beim Import "" = false (noch nicht bestaetigt).
            "equipment_profile_confirmed_complete",
            // Korrektur V5: fuenfte additive Spalte fuer explizit auf
            // "Weiß ich nicht" gesetzte Items (siehe
            // `UserBodyProfile.equipmentUnknownItemsRaw`-Doc) — aeltere
            // Importer ignorieren sie, aeltere ZIPs liefern beim Import ""
            // (kein explizites Unknown aus dieser Zeile, identisch zum
            // Vorher-Verhalten).
            "equipment_unknown_items",
            // Vier weitere additive
            // Spalten fuer die Tagesziele — gleiches Prinzip, aeltere
            // Importer ignorieren sie, aeltere ZIPs liefern beim Import nil
            // (noch kein Ziel gesetzt).
            "daily_calorie_goal_kcal", "daily_protein_goal_g",
            "daily_carb_goal_g", "daily_fat_goal_g",
            "training_focus",
            // Geraetelisten der nicht gewaehlten Trainingsorte, additiv. Die Spalten oben gelten fuer `environment`;
            // aeltere Sicherungen ohne diese Spalte lassen die abgelegten Listen beim Import stehen.
            "equipment_by_location"
        ]
        // Ernaehrungsfilter (Allergene, Ernaehrungsform, Halal, gesperrte Rezepte), additiv.
        var w = CSVWriter(headers: headers + NutritionFilterFields.csvHeaders)
        for p in profiles {
            var row: [String] = [
                id(p),
                CSVWriter.iso8601(p.birthDate),
                CSVWriter.decimal(p.heightCm),
                p.profile.rawValue,
                CSVWriter.decimal(p.goalWeightKg),
                p.environment.rawValue,
                p.firstName ?? "",
                p.coachingToneRaw,
                p.trainingGoalRaw,
                p.equipmentPreferencesRaw.joined(separator: ";"),
                p.activeDashboardWidgetsRaw.joined(separator: ";"),
                p.heroMetricSlotsRaw.joined(separator: ";"),
                String(p.weeklyWorkoutGoal),
                p.experienceTrackRaw ?? "",
                p.baselineDate.map(CSVWriter.iso8601) ?? "",
                p.baselineSourceRaw ?? "",
                p.baselineSafetyStatusRaw ?? "",
                p.baselineVersion.map(String.init) ?? "",
                p.baselinePushUpVariantRaw ?? "",
                p.baselinePushUpCleanReps.map(String.init) ?? "",
                p.baselineChairSquatCleanReps.map(String.init) ?? "",
                p.baselineChairSquatDurationSeconds.map(String.init) ?? "",
                p.baselinePullVariantRaw ?? "",
                p.baselinePullCleanReps.map(String.init) ?? "",
                CSVWriter.decimal(p.baselinePullLoadKg),
                CSVWriter.decimal(p.baselinePullRir),
                p.baselinePlankSeconds.map(String.init) ?? "",
                p.baselineCardioAnswerRaw ?? "",
                p.baselinePushSelfAssessmentRaw ?? "",
                p.baselineLegsSelfAssessmentRaw ?? "",
                p.baselinePullSelfAssessmentRaw ?? "",
                p.baselineDesiredFirstWeekIntensityRaw ?? "",
                p.equipmentAvailableItemsRaw.joined(separator: ";"),
                p.equipmentUnavailableItemsRaw.joined(separator: ";"),
                p.equipmentItemCountsRaw.joined(separator: ";"),
                CSVWriter.bool(p.equipmentProfileConfirmedComplete),
                p.equipmentUnknownItemsRaw.joined(separator: ";"),
                p.dailyCalorieGoalKcal.map(String.init) ?? "",
                p.dailyProteinGoalG.map { CSVWriter.decimal($0) } ?? "",
                p.dailyCarbGoalG.map { CSVWriter.decimal($0) } ?? "",
                p.dailyFatGoalG.map { CSVWriter.decimal($0) } ?? "",
                p.trainingFocusRaw ?? "",
                p.equipmentByLocationRaw.joined(separator: ";")
            ]
            row += p.nutritionFilterFields.csvCells
            w.appendRow(row)
        }
        return w.data()
    }

    private static func buildMeasurements(
        _ items: [BodyMeasurement],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: [
            "id", "date_utc", "age_years_at_measurement", "weight_kg",
            "neck_cm", "waist_cm", "hip_cm", "shoulder_cm", "chest_cm",
            "upper_arm_cm", "thigh_cm", "calf_cm",
            "upper_arm_left_cm", "upper_arm_right_cm",
            "thigh_left_cm", "thigh_right_cm",
            "bmi", "navy_body_fat_pct", "deurenberg_body_fat_pct",
            "selected_body_fat_pct", "fat_free_mass_kg",
            "ffmi", "normalized_ffmi", "bmr"
        ])
        for m in items {
            w.appendRow([
                id(m),
                CSVWriter.iso8601(m.date),
                String(m.ageYearsAtMeasurement),
                CSVWriter.decimal(m.weightKg),
                CSVWriter.decimal(m.neckCm),
                CSVWriter.decimal(m.waistCm),
                CSVWriter.decimal(m.hipCm),
                CSVWriter.decimal(m.shoulderCm),
                CSVWriter.decimal(m.chestCm),
                CSVWriter.decimal(m.upperArmCm),
                CSVWriter.decimal(m.thighCm),
                CSVWriter.decimal(m.calfCm),
                CSVWriter.decimal(m.upperArmLeftCm),
                CSVWriter.decimal(m.upperArmRightCm),
                CSVWriter.decimal(m.thighLeftCm),
                CSVWriter.decimal(m.thighRightCm),
                CSVWriter.decimal(m.bmi),
                CSVWriter.decimal(m.navyBodyFatPct),
                CSVWriter.decimal(m.deurenbergBodyFatPct),
                CSVWriter.decimal(m.selectedBodyFatPct),
                CSVWriter.decimal(m.fatFreeMassKg),
                CSVWriter.decimal(m.ffmi),
                CSVWriter.decimal(m.normalizedFfmi),
                CSVWriter.decimal(m.bmr)
            ])
        }
        return w.data()
    }

    private static func buildWaterLog(
        _ items: [WaterEntry],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: ["id", "date_utc", "amount_ml"])
        for e in items {
            w.appendRow([
                id(e),
                CSVWriter.iso8601(e.date),
                String(e.amountMl)
            ])
        }
        return w.data()
    }

    private static func buildPeriodicCheckIns(
        _ items: [PeriodicCheckIn],
        id: (AnyObject) -> String
    ) -> Data {
        // `exertion_feedback` additiv angehaengt (gleiches
        // Rueckwaertskompatibilitaets-Muster wie `activated_at_utc` bei
        // Plans) - ein Export von vor dieser Aenderung hat die Spalte
        // nicht, der Import liest dann `nil`, nie einen erratenen Wert.
        var w = CSVWriter(headers: [
            "id", "date_utc", "frequency_feedback", "duration_feedback",
            "had_complaints", "complaints_note", "goal_still_current",
            "exertion_feedback"
        ])
        for c in items {
            w.appendRow([
                id(c),
                CSVWriter.iso8601(c.date),
                c.frequencyFeedbackRaw.map(String.init) ?? "",
                c.durationFeedbackRaw.map(String.init) ?? "",
                c.hadComplaints.map(CSVWriter.bool) ?? "",
                c.complaintsNote ?? "",
                c.goalStillCurrent.map(CSVWriter.bool) ?? "",
                c.exertionFeedbackRaw.map(String.init) ?? ""
            ])
        }
        return w.data()
    }

    private static func buildMeals(
        _ items: [MealEntry],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: ["id", "date_utc", "meal_type"])
        for m in items {
            w.appendRow([
                id(m),
                CSVWriter.iso8601(m.date),
                m.mealTypeRaw
            ])
        }
        return w.data()
    }

    private static func buildMealItems(
        _ items: [MealItem],
        id: (AnyObject) -> String
    ) -> Data {
        // OFF-01: `known_nutrients` ist die additive Spalte, die "0 g" von
        // "unbekannt" unterscheidet (Bitzmaske, Default 0b1111 = alles
        // bekannt). Ein Backup von vor OFF-01 kennt die Spalte nicht — der
        // Importer liest dann "alle bekannt", was fuer Alt-Backups exakt
        // stimmt. Die Werte-Spalten tragen bei unbekannt den Platzhalter.
        var w = CSVWriter(headers: [
            "id", "meal_id", "catalog_id", "name_snapshot", "quantity", "unit",
            "kcal_snapshot", "protein_g_snapshot", "carbs_g_snapshot", "fat_g_snapshot",
            "known_nutrients"
        ])
        for i in items {
            // Kein `nutrientsSnapshot`-Roundtrip hier: die Snapshot-Felder
            // werden 1:1 geschrieben, die Maske sagt, welche davon Inhalt
            // sind (OFF-01).
            w.appendRow([
                id(i),
                i.meal.map { id($0) } ?? "",
                i.catalogID ?? "",
                i.nameSnapshot,
                CSVWriter.decimal(i.quantity),
                i.unitRaw,
                CSVWriter.decimal(i.kcalSnapshot),
                CSVWriter.decimal(i.proteinGSnapshot),
                CSVWriter.decimal(i.carbsGSnapshot),
                CSVWriter.decimal(i.fatGSnapshot),
                String(i.knownNutrientMaskRaw)
            ])
        }
        return w.data()
    }

    private static func buildDailyMealPlans(
        _ items: [DailyMealPlan],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: ["id", "date_utc", "generator_warning", "is_manually_adjusted"])
        for p in items {
            w.appendRow([
                id(p),
                CSVWriter.iso8601(p.date),
                p.generatorWarning ?? "",
                CSVWriter.bool(p.isManuallyAdjusted)
            ])
        }
        return w.data()
    }

    private static func buildPlannedMealAssignments(
        _ items: [PlannedMealAssignment],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: ["id", "plan_id", "recipe_id", "meal_type", "portion_multiplier"])
        for a in items {
            w.appendRow([
                id(a),
                a.plan.map { id($0) } ?? "",
                a.recipeID,
                a.mealTypeRaw,
                // Ungerundet: `CSVWriter.decimal` schneidet nach zwei Stellen ab, damit sänken
                // zielskalierte Tagespläne beim Zurückspielen unter ihr Ziel.
                String(a.portionMultiplier)
            ])
        }
        return w.data()
    }

    /// Online-Food-Lookup: nur online importierte/manuell angelegte
    /// Katalogeintraege (`source != .seeded`, bereits beim Fetch gefiltert).
    /// `catalog_id` ist die stabile, beim Anlegen einmalig generierte UUID —
    /// braucht keine zusaetzliche Export-Lauf-lokale `id`-Spalte, weil kein
    /// anderes CSV per FK auf diese Zeilen verweist (`meal_items.catalog_id`
    /// referenziert dieselbe stabile ID direkt, siehe `buildMealItems`).
    private static func buildCustomFoodCatalog(
        _ items: [FoodCatalogEntry]
    ) -> Data {
        // OFF-01: `known_nutrients` markiert unbekannte Werte (Bit 0 = kcal,
        // 1 = Protein, 2 = Kohlenhydrate, 3 = Fett; Default/fehlend = alle
        // bekannt). Ohne die Spalte waere "fehlend" nach einem Restore eine
        // erfundene 0.
        var w = CSVWriter(headers: [
            "catalog_id", "display_name", "source", "category",
            "kcal_per_100g", "protein_per_100g", "carbs_per_100g", "fat_per_100g",
            "piece_weight_grams", "density_grams_per_ml", "known_nutrients", "product_code"
        ])
        for e in items {
            w.appendRow([
                e.catalogID,
                e.displayName ?? "",
                e.source.rawValue,
                e.category.rawValue,
                CSVWriter.decimal(e.kcalPer100g),
                CSVWriter.decimal(e.proteinPer100g),
                CSVWriter.decimal(e.carbsPer100g),
                CSVWriter.decimal(e.fatPer100g),
                CSVWriter.decimal(e.pieceWeightGrams),
                CSVWriter.decimal(e.densityGramsPerMl),
                String(e.knownNutrientMaskRaw),
                e.productCode ?? ""
            ])
        }
        return w.data()
    }

    private static func buildPlans(
        _ items: [TrainingPlan],
        id: (AnyObject) -> String
    ) -> Data {
        // `generator_input_raw` als additive Spalte - ohne sie
        // war "neu rechnen" nach jedem Export/Import-Roundtrip (Backup-
        // Restore eingeschlossen) fuer JEDEN Wizard-generierten Plan
        // stillschweigend deaktiviert (`plan.generatorInput` kam als `nil`
        // zurueck). Gleiches additiv-rueckwaertskompatibles Muster wie DEL-203
        // (`weekly_workout_goal`): aeltere Importer/aeltere ZIPs kennen die
        // Spalte nicht, kein formatVersion-Bump noetig.
        // `activated_at_utc` additiv (gleiches Muster wie
        // `generator_input_raw` oben) - ein Backup von vor P6.1 hat die
        // Spalte nicht, der Import liest dann `nil` (unbekannt), NIE ein
        // erfundenes "jetzt".
        // `review_completed_at_utc`/`review_decision`/
        // `review_observation_started_at_utc` additiv, gleiches Prinzip -
        // ein Backup von vor P7.3 hat die Spalten nicht, der Import liest
        // dann `nil` (noch nie abgeschlossen bzw. kein Beobachtungs-
        // Fallback), NIE ein erfundenes Datum/Ergebnis.
        // P8 Stufe 3: `block_review_history_json` additiv, gleiches Prinzip -
        // ein Backup von vor diesem Feld hat die Spalte nicht, der Import
        // liest dann `nil` (die drei Altfelder oben bleiben die einzige
        // bekannte Historie, siehe `FourWeekReviewDueStatus.history(for:)`),
        // NIE eine erfundene Blockhistorie.
        var w = CSVWriter(headers: [
            "id", "name", "custom_name", "program_type", "description",
            "weeks", "is_active", "target_environment", "is_template",
            "progression_target_rir_override", "localization_key",
            "generator_input_raw", "generation_source", "activated_at_utc",
            "review_completed_at_utc", "review_decision", "review_observation_started_at_utc",
            "block_review_history_json"
        ])
        for p in items {
            w.appendRow([
                id(p),
                p.name,
                p.customName ?? "",
                p.programType,
                p.descriptionText,
                String(p.weeks),
                CSVWriter.bool(p.isActive),
                p.targetEnvironment.rawValue,
                CSVWriter.bool(p.isTemplate),
                p.progressionTargetRIROverride.map { CSVWriter.decimal(Double($0)) } ?? "",
                p.localizationKey ?? "",
                p.generatorInputRaw ?? "",
                p.generationSourceRaw,
                p.activatedAt.map(CSVWriter.iso8601) ?? "",
                p.reviewCompletedAt.map(CSVWriter.iso8601) ?? "",
                p.reviewDecisionRaw ?? "",
                p.reviewObservationStartedAt.map(CSVWriter.iso8601) ?? "",
                p.blockReviewHistoryJSON ?? ""
            ])
        }
        return w.data()
    }

    private static func buildDays(
        _ items: [TrainingDay],
        id: (AnyObject) -> String
    ) -> Data {
        // `time_format`/`time_cap_minutes` als additive
        // Spalten - ohne sie verlor ein AMRAP/EMOM/Auf-Zeit-Tag nach jedem
        // Export/Import-Roundtrip sein Zeitformat komplett und wurde beim
        // naechsten Start faelschlich in ActiveWorkoutView statt
        // TimedWorkoutPlayerView geroutet.
        //
        // `generation_fingerprint`/`generator_sequence_index`
        // fehlten hier komplett - jeder mit "Plan bauen" erzeugte Plan
        // verlor nach einem Export/Import-Roundtrip (inkl. jedem
        // BackupService-Restore) stillschweigend seinen sequenceIndex.
        // `PlanGeneratorInstantiator.recalculate` ueberspringt Tage ohne
        // `generatorSequenceIndex` komplett
        // - "Neu rechnen" tat danach fuer den ganzen Plan dauerhaft nichts
        // mehr, ohne jeden Fehler.
        // Nutzer-Feedback (13. August, zweite Runde): `circuit_rounds`/
        // `circuit_rest_seconds`/`circuit_mode` als additive Spalten -
        // gleiches Bugfix-Muster wie `time_format`/`time_cap_minutes` oben,
        // sonst verliert ein Zirkel-Tag diese drei Felder nach jedem
        // Export/Import-Roundtrip.
        // Paket 2 (Komponente 4, Persistenz/Kompatibilität): gleiches
        // additive-Spalten-Muster für die sechs `endurance*`-Felder -
        // sonst verliert ein strukturierter Ausdauertag seine Konfiguration
        // nach jedem Export/Import-Roundtrip.
        var w = CSVWriter(headers: [
            "id", "plan_id", "name", "custom_name", "weekday",
            "type", "next_intensity", "localization_key",
            "time_format", "time_cap_minutes",
            "circuit_rounds", "circuit_rest_seconds", "circuit_mode",
            "endurance_warmup_seconds", "endurance_cooldown_seconds",
            "endurance_interval_rounds", "endurance_work_duration_seconds",
            "endurance_work_distance_km", "endurance_rest_duration_seconds",
            "generation_fingerprint", "generator_sequence_index",
            "endurance_sport_kind",
            // Phase B (Laufcoaching Dual-Path, Task 5): additive Spalte,
            // gleiches Muster wie oben - ohne sie wuerde ein exportierter
            // und re-importierter Plan jeden echten Auto-Ruhetag
            // stillschweigend auf `false` zuruecksetzen.
            "is_auto_filled_placeholder"
        ])
        for d in items {
            w.appendRow([
                id(d),
                d.plan.map { id($0) } ?? "",
                d.name,
                d.customName ?? "",
                String(d.weekday),
                d.type.rawValue,
                d.nextIntensity.rawValue,
                d.localizationKey ?? "",
                d.timeFormat?.rawValue ?? "",
                d.timeCapMinutes.map(String.init) ?? "",
                d.circuitRounds.map(String.init) ?? "",
                d.circuitRestSeconds.map(String.init) ?? "",
                d.circuitMode?.rawValue ?? "",
                d.enduranceWarmupDurationSeconds.map(String.init) ?? "",
                d.enduranceCooldownDurationSeconds.map(String.init) ?? "",
                d.enduranceIntervalRounds.map(String.init) ?? "",
                d.enduranceWorkDurationSeconds.map(String.init) ?? "",
                CSVWriter.decimal(d.enduranceWorkDistanceKm),
                d.enduranceRestDurationSeconds.map(String.init) ?? "",
                d.generationFingerprint ?? "",
                d.generatorSequenceIndex.map(String.init) ?? "",
                d.enduranceSportKind?.rawValue ?? "",
                CSVWriter.bool(d.isAutoFilledPlaceholder)
            ])
        }
        return w.data()
    }

    private static func buildExercises(
        _ items: [Exercise],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: [
            "id", "day_id", "name", "custom_name",
            // Stabile Rueckreferenz auf
            // custom_exercises.csv's "template_id" — ueberlebt ein
            // Umbenennen der Vorlage, anders als "name" (reiner Snapshot).
            "exercise_template_id",
            "sets", "reps_min", "reps_max", "rest_seconds",
            "notes", "suggested_weight_kg", "order_index",
            "target_rir", "weight_reduced_note",
            "is_cardio", "is_time_based", "is_archived",
            "smart_progression_enabled", "progression_step",
            "is_compound", "target_distance_km", "target_duration_minutes",
            "cardio_equipment", "primary_muscle", "equipment",
            "superset_id", "role",
            "systemic_fatigue_factor", "local_muscle_damage_factor",
            "cns_demand_factor", "axial_load_factor",
            "technical_complexity_factor", "recovery_class",
            // Additive Spalte. Sichert das Original-Gewicht, falls
            // der Export mitten in einer Deload-Woche passiert —
            // sonst wären nur die halbierten Gewichte im Backup.
            "deload_original_weight",
            // Additive Spalte. `swappedFromOriginal` zeigt bei einer
            // getauschten Übung auf die ursprüngliche
            // Übung. Ohne die Spalte war das Original nach einem Restore nicht
            // mehr herleitbar — der User konnte den Tausch nicht
            // zurücknehmen. Enthält die Export-ID der Original-Übung.
            "swapped_from_original",
            "endurance_sport_kind",
            // Phase 5: additive Spalten. Ziel-Pace und Coaching-
            // Begruendung (Lauf-Coach-Plaene) fehlten im Backup — nach dem
            // Restore war die Pace weg, und weil sie im Tages-Fingerprint
            // steckt, ueberspringt "Neu rechnen" den Tag als editiert.
            "target_pace_minutes_per_km", "coaching_rationale",
            // Additive Spalte: Zeitpunkt des letzten Deload-Endes - ohne sie fuellte nach einem Restore wieder
            // der Satz aus der Deload-Woche vor.
            "deload_restored_at_utc",
            // Additive Spalte: ohne sie holt der Rueckweg zum alten Trainingsort die
            // beim Wechsel ausgeblendeten Uebungen nach einem Restore nicht mehr zurueck.
            "archived_by_environment_change"
        ])
        for e in items {
            // Imperatives Append statt großem Array-Literal — Swift's
            // Type-Inference gibt bei 30+ Heterogen-Elementen mit Optionals
            // und ?? auf ("unable to type-check this expression in
            // reasonable time"). Step-by-step ist trivial inferierbar.
            var row: [String] = []
            row.append(id(e))
            row.append(e.day.map { id($0) } ?? "")
            row.append(e.name)
            row.append(e.customName ?? "")
            row.append(e.exerciseTemplateID?.uuidString ?? "")
            row.append(String(e.sets))
            row.append(String(e.repsMin))
            row.append(String(e.repsMax))
            row.append(String(e.restSeconds))
            row.append(e.notes ?? "")
            row.append(CSVWriter.decimal(e.suggestedWeight))
            row.append(String(e.orderIndex))
            row.append(CSVWriter.decimal(Double(e.targetRir), fractionDigits: 1))
            row.append(e.weightReducedNote ?? "")
            row.append(CSVWriter.bool(e.isCardio))
            row.append(CSVWriter.bool(e.isTimeBased))
            row.append(CSVWriter.bool(e.isArchived))
            row.append(CSVWriter.bool(e.smartProgressionEnabled))
            row.append(CSVWriter.decimal(e.progressionStep))
            row.append(CSVWriter.bool(e.isCompound))
            row.append(CSVWriter.decimal(e.targetDistanceKm))
            row.append(e.targetDurationMinutes.map(String.init) ?? "")
            row.append(e.cardioEquipmentRaw ?? "")
            row.append(e.primaryMuscleRaw ?? "")
            row.append(e.equipmentRaw ?? "")
            row.append(e.supersetId?.uuidString ?? "")
            row.append(e.roleRaw)
            row.append(CSVWriter.decimal(e.systemicFatigueFactor))
            row.append(CSVWriter.decimal(e.localMuscleDamageFactor))
            row.append(CSVWriter.decimal(e.cnsDemandFactor))
            row.append(CSVWriter.decimal(e.axialLoadFactor))
            row.append(CSVWriter.decimal(e.technicalComplexityFactor))
            row.append(e.recoveryClassRaw)
            row.append(CSVWriter.decimal(e.deloadOriginalWeight))
            row.append(e.swappedFromOriginal.map { id($0) } ?? "")
            row.append(e.enduranceSportKindRaw ?? "")
            // 4 Nachkommastellen: der Fingerprint hasht die Pace als volle
            // Double-Beschreibung, 2 Stellen (Gewichts-Konvention) verschoeben ihn.
            row.append(CSVWriter.decimal(e.targetPaceMinutesPerKm, fractionDigits: 4))
            row.append(e.coachingRationale ?? "")
            row.append(e.deloadRestoredAt.map { CSVWriter.iso8601($0) } ?? "")
            row.append(CSVWriter.bool(e.archivedByEnvironmentChange))
            w.appendRow(row)
        }
        return w.data()
    }

    private static func buildWorkouts(
        _ items: [WorkoutSession],
        id: (AnyObject) -> String
    ) -> Data {
        // Die sieben Zeitformat-Ergebnisfelder fehlten
        // komplett als additive Spalten - eine abgeschlossene AMRAP/EMOM/
        // Auf-Zeit-Session (Runden, Restwdh., Zielzeit, ...) verlor ihr
        // Ergebnis vollstaendig bei jedem Export/Import-Roundtrip bzw.
        // Backup-Restore, obwohl Dauer/Volumen korrekt erhalten blieben.
        // Additive Spalte
        // `for_time_checked_rounds_raw` - sonst wuerde ein Backup/Restore
        // waehrend einer laufenden Auf-Zeit-Session denselben Fortschritt
        // verlieren, den `ForTimePlayerView` jetzt bei "Training
        // fortsetzen" korrekt erhaelt.
        var w = CSVWriter(headers: [
            "id", "start_time_utc", "end_time_utc", "duration_minutes",
            "exercise_count", "total_sets", "total_volume_kg",
            "notes", "is_completed", "is_rest_day", "is_ad_hoc",
            "day_name_snapshot", "session_feeling",
            "gear_id", "day_id",
            "time_format_snapshot", "rounds_completed", "partial_reps",
            "partial_reps_exercise_name", "finish_time_seconds",
            "for_time_checked_rounds_raw",
            "completed_minute_count",
            "circuit_rounds_completed", "circuit_rest_end_date_utc",
            "circuit_current_round_checked_raw",
            "completed_target",
            "endurance_phase", "endurance_current_round_number",
            "endurance_rounds_completed", "endurance_phase_end_date_utc",
            "endurance_paused_remaining_seconds",
            "endurance_warmup_skipped", "endurance_cooldown_skipped",
            "import_source_name", "healthkit_sample_uuid",
            // P8 Stufe-2: additive Spalten fuer den eingefrorenen
            // Tagesinhalts-Snapshot. `content_snapshot_json` traegt die
            // komplette, bereits versionierte Payload 1:1 weiter (inkl.
            // `schemaVersion`) - der Export entscheidet/interpretiert
            // nichts, er sichert nur. Fehlt die Spalte in einem Altbackup,
            // liefert der Import `nil` (= "nie erfasst"), niemals ein
            // nachtraeglich erfundener Startzustand.
            "content_snapshot_json", "content_snapshot_captured_at_utc",
            // Additive Spalte: bei zwei gleichnamigen Stationen entscheidet nur der
            // Index, an welcher die angebrochene AMRAP-Runde haengt.
            "partial_reps_exercise_index"
        ])
        for s in items {
            var row: [String] = [
                id(s),
                CSVWriter.iso8601(s.startTime),
                CSVWriter.iso8601(s.endTime),
                String(s.durationMinutes),
                String(s.exerciseCount),
                String(s.totalSets),
                CSVWriter.decimal(s.totalVolumeKg),
                s.notes ?? "",
                CSVWriter.bool(s.isCompleted),
                CSVWriter.bool(s.isRestDay),
                CSVWriter.bool(s.isAdHoc),
                s.dayName ?? "",
                s.sessionFeeling.map(String.init) ?? "",
                s.gear.map { id($0) } ?? "",
                s.day.map { id($0) } ?? "",
                s.timeFormatSnapshot?.rawValue ?? "",
                s.roundsCompleted.map(String.init) ?? "",
                s.partialReps.map(String.init) ?? "",
                s.partialRepsExerciseName ?? "",
                s.finishTimeSeconds.map(String.init) ?? ""
            ]
            row.append(s.forTimeCheckedRoundsRaw ?? "")
            row.append(s.completedMinuteCount.map(String.init) ?? "")
            row.append(s.circuitRoundsCompleted.map(String.init) ?? "")
            row.append(s.circuitRestEndDate.map { CSVWriter.iso8601($0) } ?? "")
            row.append(s.circuitCurrentRoundCheckedRaw ?? "")
            row.append(CSVWriter.bool(s.completedTarget))
            row.append(s.endurancePhase?.rawValue ?? "")
            row.append(s.enduranceCurrentRoundNumber.map(String.init) ?? "")
            row.append(s.enduranceRoundsCompleted.map(String.init) ?? "")
            row.append(s.endurancePhaseEndDate.map { CSVWriter.iso8601($0) } ?? "")
            row.append(s.endurancePausedRemainingSeconds.map(String.init) ?? "")
            row.append(CSVWriter.bool(s.enduranceWarmupSkipped))
            row.append(CSVWriter.bool(s.enduranceCooldownSkipped))
            row.append(s.importSourceName ?? "")
            row.append(s.healthKitSampleUUID ?? "")
            row.append(s.contentSnapshotJSON ?? "")
            row.append(s.contentSnapshotCapturedAt.map { CSVWriter.iso8601($0) } ?? "")
            row.append(s.partialRepsExerciseIndex.map(String.init) ?? "")
            w.appendRow(row)
        }
        return w.data()
    }

    private static func buildLogs(
        _ items: [ExerciseLog],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: [
            "id", "session_id", "exercise_id",
            "date_utc", "set_index",
            "weight_kg", "reps", "rpe", "rir", "comment",
            "exercise_name_snapshot",
            "exercise_template_id_snapshot",
            "exercise_is_cardio_snapshot", "exercise_is_time_based_snapshot",
            "exercise_cardio_equipment_snapshot",
            "exercise_endurance_sport_kind_snapshot",
            "exercise_role_snapshot",
            "exercise_order_index_snapshot",
            "distance_km", "duration_seconds"
        ])
        for l in items {
            // Step-by-step append, gleiches Argument wie bei buildExercises.
            var row: [String] = []
            row.append(id(l))
            row.append(l.session.map { id($0) } ?? "")
            row.append(l.exercise.map { id($0) } ?? "")
            row.append(CSVWriter.iso8601(l.date))
            row.append(String(l.setIndex))
            row.append(CSVWriter.decimal(l.weight))
            row.append(String(l.reps))
            row.append(CSVWriter.decimal(l.rpe, fractionDigits: 1))
            row.append(CSVWriter.decimal(Double(l.rir), fractionDigits: 1))
            row.append(l.comment ?? "")
            row.append(l.exerciseNameSnapshot ?? "")
            row.append(l.exerciseTemplateIDSnapshot?.uuidString ?? "")
            row.append(CSVWriter.bool(l.exerciseIsCardioSnapshot))
            row.append(CSVWriter.bool(l.exerciseIsTimeBasedSnapshot))
            row.append(l.exerciseCardioEquipmentSnapshot ?? "")
            row.append(l.exerciseEnduranceSportKindSnapshot ?? "")
            row.append(l.exerciseRoleSnapshot ?? "")
            row.append(l.exerciseOrderIndexSnapshot.map(String.init) ?? "")
            row.append(CSVWriter.decimal(l.distanceKm))
            row.append(l.durationSeconds.map(String.init) ?? "")
            w.appendRow(row)
        }
        return w.data()
    }

    private static func buildPRs(
        _ items: [PersonalRecordEntry],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: [
            "id", "date_utc", "exercise_name",
            // Stabile Vorlagen-ID, leer
            // fuer WOD-Zeitformat-PRs (exercise_name traegt dort den
            // WOD-Namen) sowie fuer nicht per Backfill aufloesbare Alt-PRs.
            "exercise_template_id",
            "kind",
            "value", "previous_value", "weight_kg", "reps",
            "cardio_equipment", "session_id"
        ])
        for p in items {
            w.appendRow([
                id(p),
                CSVWriter.iso8601(p.date),
                p.exerciseName,
                p.exerciseTemplateID?.uuidString ?? "",
                p.kindRaw,
                CSVWriter.decimal(p.value),
                CSVWriter.decimal(p.previousValue),
                CSVWriter.decimal(p.weightKg),
                String(p.reps),
                p.cardioEquipmentRaw ?? "",
                p.session.map { id($0) } ?? ""
            ])
        }
        return w.data()
    }

    private static func buildGear(
        _ items: [Gear],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: [
            "id", "name", "type", "max_distance_km",
            "current_distance_km", "is_active", "created_at_utc"
        ])
        for g in items {
            w.appendRow([
                id(g),
                g.name,
                g.type.rawValue,
                CSVWriter.decimal(g.maxDistanceKm),
                CSVWriter.decimal(g.currentDistanceKm),
                CSVWriter.bool(g.isActive),
                CSVWriter.iso8601(g.createdAt)
            ])
        }
        return w.data()
    }

    private static func buildSettings() -> Data {
        var w = CSVWriter(headers: ["key", "value"])
        for (key, value) in SettingsPortability.collect() {
            w.appendRow([key, value])
        }
        return w.data()
    }

    private static func buildCustomExercises(
        _ items: [ExerciseTemplate],
        id: (AnyObject) -> String
    ) -> Data {
        var w = CSVWriter(headers: [
            "id", "template_id", "name", "equipment", "primary_muscle",
            "is_custom", "difficulty_level",
            "is_system_compound", "is_time_based", "is_cardio",
            "localization_key", "is_system_provided",
            "systemic_fatigue_factor", "local_muscle_damage_factor",
            "cns_demand_factor", "axial_load_factor",
            "technical_complexity_factor", "recovery_class",
            "custom_media_filename", "custom_youtube_url"
        ])
        for t in items {
            w.appendRow([
                id(t),
                // Die STABILE Vorlagen-ID
                // (anders als die obige "id"-Spalte, die nur ein pro Export-
                // Lauf frisch generierter Cross-CSV-Schluessel ist). Wird beim
                // Import 1:1 wiederhergestellt, damit exercise_template_id auf
                // Exercise/ExerciseLog/PersonalRecordEntry weiter aufloest.
                t.id.uuidString,
                t.name,
                t.equipment.rawValue,
                t.primaryMuscle.rawValue,
                CSVWriter.bool(t.isCustom),
                t.difficultyLevel.rawValue,
                CSVWriter.bool(t.isSystemCompound),
                CSVWriter.bool(t.isTimeBased),
                CSVWriter.bool(t.isCardio),
                t.localizationKey ?? "",
                CSVWriter.bool(t.isSystemProvided),
                CSVWriter.decimal(t.systemicFatigueFactor),
                CSVWriter.decimal(t.localMuscleDamageFactor),
                CSVWriter.decimal(t.cnsDemandFactor),
                CSVWriter.decimal(t.axialLoadFactor),
                CSVWriter.decimal(t.technicalComplexityFactor),
                t.recoveryClassRaw,
                t.customMediaFilename ?? "",
                t.customYouTubeURL ?? ""
            ])
        }
        return w.data()
    }
}

// MARK: - Pretty JSON Encoder

private extension JSONEncoder {
    static var prettyEncoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

#endif
