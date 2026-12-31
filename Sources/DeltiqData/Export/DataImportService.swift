// Symmetrisch zu DataExportService. Akzeptiert ein ZIP-Archiv, das vom
// Export-Pfad (oder einem schema-kompatiblen anderen Tool) erzeugt wurde,
// und merged die Daten in den aktiven SwiftData-Container.
//
// **Konflikt-Strategie**: Append-only mit Duplikat-Erkennung. Wir löschen
// im Modus `appendOnly` niemals bestehende Daten — der User behält jede
// Trainings-Session und jeden PR. Doppelte Zeilen (gleicher natürlicher
// Schlüssel) werden übersprungen, nicht überschrieben. Ausnahmen sind die
// Singletons, die ein Restore bewusst zurückbringen soll:
//   - UserBodyProfile: existiert → wird IN-PLACE mit den Backup-Werten
//     überschrieben (DEL-191, siehe `importProfile`)
//   - App-Einstellungen (settings.csv): Whitelist-Keys überschreiben die
//     aktuellen Werte (`SettingsPortability.apply`)
//   - BodyMeasurement: skip wenn `date` + `weightKg` matchen
//   - WaterEntry: skip wenn `date` + `amountMl` matchen
//   - Gear: skip wenn `name` + `type` matchen
//   - ExerciseTemplate (custom): skip wenn `name` matched (case-insensitive)
//   - TrainingPlan: IMMER als neuer Plan, da User mehrere
//     gleich-benannte Pläne haben können (z.B. Push/Pull/Legs Mk1 vs Mk2)
//   - WorkoutSession: skip wenn `startTime` (ISO-Sekunde) matched
//   - ExerciseLog: skip wenn session+setIndex+exerciseNameSnapshot match
//   - PersonalRecordEntry: skip wenn date+exerciseName+kind match
//
// **Fehlerbehandlung**: Pro-Zeile-resilient. Eine kaputte Date-Spalte in
// row 47 verwirft NUR diese Zeile; der Rest der CSV läuft weiter. Alle
// verworfenen Zeilen landen in einer `errors.csv`, die die UI als Share-
// Anhang anbietet. Der Hauptimport selbst wirft nur bei strukturellen
// Schäden (kaputtes ZIP, fehlendes meta.json, inkompatible formatVersion).

#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore
import ZIPFoundation

public enum DataImportStrategy: String, Sendable, CaseIterable {
    /// Default. Fügt fehlende Zeilen hinzu, erkennt Duplikate über
    /// natürliche Schlüssel (date+name etc.) und überspringt sie — keine
    /// bestehenden Workouts, Rekorde, Messungen oder Pläne werden gelöscht
    /// oder verändert. Ausnahmen: Profil und App-Einstellungen werden mit den
    /// Werten aus dem Archiv überschrieben (die Ernährungsfilter dabei nie
    /// gelockert), und Pläne werden immer als neue Pläne angelegt. Essenspläne
    /// kommen nur für Tage dazu, die noch keine Mahlzeiten haben.
    case appendOnly

    /// Destruktiv. Löscht ALLE User-Daten (Profile, Workouts, Logs, Maße,
    /// Pläne, Custom-Templates, Gear, Water, PRs) und installiert dann
    /// das Backup. Sinnvoll für "Neues Gerät / Account-Wechsel"-Flow.
    /// **Anwendung erfordert UI-Warnung mit destruktivem Confirm.**
    case replace
}

/// Live-Progress-Tick, den der ImportService an einen optionalen
/// Handler weiterreicht. Pro CSV-Phase einmal — die UI rendert daraus eine
/// Linear-ProgressView + aktuellen Dateinamen.
///
/// `phase` ist ein stabiler Identifier (z.B. `"workouts.csv"`), keine
/// lokalisierte Anzeige — die UI mappt das auf einen Catalog-Key. So
/// kann die Lokalisierung an einem Ort liegen und der Service bleibt
/// sprachfest.
public struct ImportProgress: Sendable, Equatable {
    public let phase: String
    public let filesCompleted: Int
    public let filesTotal: Int

    public var fraction: Double {
        guard filesTotal > 0 else { return 0 }
        return Double(filesCompleted) / Double(filesTotal)
    }
}

/// Ergebnis eines erfolgreich gestarteten Imports. Auch wenn Errors aufgetreten
/// sind: das ist KEIN throwing-error — die UI rendert den Result mit
/// Imported/Skipped/Failed-Zähler und der User kann errors.csv teilen.
public struct DataImportResult: Sendable {
    public let formatVersion: String
    public let exportedAt: String
    public let imported: [String: Int]   // filename → inserted row count
    public let skipped:  [String: Int]   // filename → duplicate row count (kept original)
    public let errorRows: Int
    /// CSV mit den fehlgeschlagenen Zeilen — exact-shape: file,line,reason.
    /// Nil wenn `errorRows == 0`.
    public let errorsCSV: Data?

    public var totalImported: Int { imported.values.reduce(0, +) }
    public var totalSkipped:  Int { skipped.values.reduce(0, +) }
}

/// Ergebnis des Trockenlaufs — was steckt in dieser Datei?
public struct DataImportPreview: Sendable {
    public let formatVersion: String
    public let exportedAt: String
    public let appVersion: String
    /// Zeilen pro CSV-Datei (ohne Header).
    public let rowCountsByFile: [String: Int]
    /// Enthaelt das Backup einen aktiven Trainingsplan? Der Punkt, an dem sich
    /// ein Import am sichtbarsten auf den Alltag auswirkt.
    public let containsActivePlan: Bool
    /// Dateien, die nicht als UTF-8/CSV lesbar waren. Diese
    /// durften bisher NICHT als "0 Zeilen" (= echte Leerdatei) erscheinen,
    /// weil der Nutzer sonst faelschlich glaubt, die Vorschau haette alles
    /// korrekt erfasst, waehrend eine kaputte Datei stillschweigend aus
    /// `nonEmptyFiles` herausfiel.
    public let unparsableFiles: [String]

    public init(
        formatVersion: String,
        exportedAt: String,
        appVersion: String,
        rowCountsByFile: [String: Int],
        containsActivePlan: Bool,
        unparsableFiles: [String] = []
    ) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.rowCountsByFile = rowCountsByFile
        self.containsActivePlan = containsActivePlan
        self.unparsableFiles = unparsableFiles
    }

    public var totalRows: Int { rowCountsByFile.values.reduce(0, +) }

    /// Dateien mit Inhalt, alphabetisch — fuer eine stabile Anzeige-Reihenfolge.
    public var nonEmptyFiles: [(name: String, rows: Int)] {
        rowCountsByFile
            .filter { $0.value > 0 }
            .sorted { $0.key < $1.key }
            .map { (name: $0.key, rows: $0.value) }
    }
}

public enum DataImportService {

    /// Mit welchen `formatVersion`s der Importer kompatibel ist. Patch- und
    /// Minor-Bumps werden toleriert (additive Felder), Major-Bumps explicit
    /// gefilet — sonst frisst der Importer Daten, die er nicht versteht.
    public static let supportedMajorVersion = 1

    /// App-weit laeuft hoechstens ein Import: zwei parallele Laeufe vermischen
    /// Loeschen und Einfuegen und koennen Autosave ausgeschaltet zuruecklassen.
    @MainActor static var isImporting = false

    /// Testnaht fuer einen deterministischen Speicherfehlschlag (analog
    /// `FourWeekReviewDueStatus.saveOverrideForTesting`). Ersetzt nur den
    /// abschliessenden Import-Save; nur `@testable import DeltiqData` setzt sie.
    @MainActor static var saveOverrideForTesting: ((ModelContext) throws -> Void)?

    @MainActor
    private static func commit(_ context: ModelContext) throws {
        if let saveOverrideForTesting {
            try saveOverrideForTesting(context)
            return
        }
        try context.save()
    }

    /// Hauptentry. Wirft bei strukturellen Fehlern (kaputtes ZIP, fehlendes
    /// meta.json, falsche formatVersion). Reihen-lokale Fehler landen im
    /// Result.
    ///
    /// `progressHandler` wird vor jeder Phase einmal aufgerufen. Bei großen
    /// Backups (Jahre History) braucht der Import sonst sichtbar mehrere
    /// Sekunden — der User soll sehen, dass die App nicht hängt. Der
    /// Handler MUSS thread-safe sein (er läuft auf dem ImportService-Actor,
    /// nicht zwingend Main); UI-Code im Handler also via `Task { @MainActor }`
    /// oder analog dispatchen.
    ///
    /// `async`, damit zwei Dinge
    /// off-Main laufen koennen: das Entpacken/Parsen (`extractAndValidate` —
    /// reine Byte-/Foundation-Arbeit, kein `ModelContext`, sicher per
    /// `Task.detached`) UND, innerhalb von `runImport` (`@MainActor`, da dort
    /// SwiftData geschrieben wird), ein `Task.yield()` je Datei-Phase, damit
    /// die UI den `progressHandler`-Tick tatsaechlich noch rendern kann,
    /// bevor der naechste (synchrone) Insert-Batch laeuft.
    public static func performImport(
        zipData: Data,
        context: ModelContext,
        strategy: DataImportStrategy = .appendOnly,
        progressHandler: (@Sendable (ImportProgress) -> Void)? = nil
    ) async throws -> DataImportResult {

        // 1) ZIP entpacken.
        //
        // Vorherige Approaches haben in Release-Builds nicht zuverlässig
        // funktioniert:
        //   - Closure-Consumer-Pattern (`archive.extract(entry) { chunk in
        //     buffer.append(chunk) }`) lieferte teilweise leere Buffer mit
        //     Whole-Module-Optimization.
        //   - Per-Entry `archive.extract(entry, to: url)` lieferte bei
        //     DEFLATE-komprimierten Files (compressedSize < uncompressedSize)
        //     teilweise nur den Header-Teil — die CSV-Reader sahen dann nur
        //     die erste Zeile (Spaltennamen), keine Daten. Resultat: 0/0
        //     für alle Files trotz validem ZIP-Inhalt.
        //
        // Jetzt nutzen wir `FileManager.default.unzipItem(at:to:)` — die
        // High-Level-Convenience-API aus ZIPFoundation. Das ist die
        // battle-tested Variante, die intern die komplette Decompression-
        // Pipeline fährt und die FileManager benutzt für Disk-IO. Trade-off:
        // wir müssen die ZIP-Bytes erst auf Disk schreiben, weil
        // unzipItem nur URL-zu-URL kann (keine Data-Variante). Bei einem
        // Power-User-Backup mit ~50KB-ZIP ist die zusätzliche Disk-IO
        // vernachlässigbar.
        // Entpacken + Validieren liegt in `extractAndValidate`, damit
        // der Dry-Run (`preview`) EXAKT dieselben Pruefungen durchlaeuft. Eine
        // zweite Kopie waere genau die Art Divergenz, bei der die Vorschau
        // "sieht gut aus" sagt und der Import danach scheitert.
        //
        // `extractAndValidate` beruehrt kein `ModelContext`/SwiftData-Objekt —
        // sicher per `Task.detached`, haelt den Main-Thread waehrend des
        // potenziell teuren Entpackens (grosse Historie) responsiv.
        let (files, meta) = try await Task.detached {
            try extractAndValidate(zipData: zipData)
        }.value
        return try await runImport(
            files: files,
            meta: meta,
            context: context,
            strategy: strategy,
            progressHandler: progressHandler
        )
    }

    /// Trockenlauf. Entpackt und validiert das ZIP genau wie ein
    /// echter Import, schreibt aber NICHTS. Liefert, was in der Datei steckt,
    /// damit der User vor dem Zugriff auf seinen Bestand sieht, ob es die
    /// richtige Datei ist.
    ///
    /// Bewusst KEINE Simulation der Duplikat-Erkennung: die haenge an den
    /// Importern und muesste hier nachgebaut werden — eine zweite Wahrheit,
    /// die mit der ersten auseinanderlaeuft und dann falsche Zahlen
    /// verspricht. Die Vorschau beantwortet stattdessen die Frage, die der
    /// User wirklich hat: "ist das die richtige Datei, und wie viel steckt
    /// drin — verglichen mit dem, was ich jetzt habe?"
    public static func preview(zipData: Data) throws -> DataImportPreview {
        let (files, meta) = try extractAndValidate(zipData: zipData)

        var rowCounts: [String: Int] = [:]
        var unparsableFiles: [String] = []
        for (name, data) in files where name.hasSuffix(".csv") {
            guard let text = String(data: data, encoding: .utf8),
                  let reader = try? CSVReader(text) else {
                unparsableFiles.append(name)
                continue
            }
            rowCounts[name] = reader.rows().count
        }

        var containsActivePlan = false
        if let plans = files["plans.csv"],
           let text = String(data: plans, encoding: .utf8),
           let reader = try? CSVReader(text) {
            containsActivePlan = reader.rows().contains { ($0.bool("is_active") ?? false) }
        }

        return DataImportPreview(
            formatVersion: meta.formatVersion,
            exportedAt: meta.exportedAt,
            appVersion: meta.appVersion,
            rowCountsByFile: rowCounts,
            containsActivePlan: containsActivePlan,
            unparsableFiles: unparsableFiles.sorted()
        )
    }

    /// Entpackt das ZIP und fuehrt alle Struktur-Pruefungen durch, ohne den
    /// `ModelContext` anzufassen.
    private static func extractAndValidate(zipData: Data) throws -> ([String: Data], MetaPayload) {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("deltiq-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let zipFileURL = tmpDir.appendingPathComponent("import.zip")
        try zipData.write(to: zipFileURL)

        // Vor dem Entpacken: Groessen und Namen laut Inhaltsverzeichnis.
        let archive: Archive
        do {
            archive = try Archive(url: zipFileURL, accessMode: .read)
        } catch {
            throw ImportError.zipNotReadable
        }
        let entries = archive.filter { $0.type == .file }
            .map { (path: $0.path, size: $0.uncompressedSize) }
        if let problem = ImportArchiveCheck.problem(in: entries) {
            switch problem {
            case .tooLarge: throw ImportError.archiveTooLarge
            case .duplicateName(let name): throw ImportError.duplicateFile(name)
            }
        }

        let extractedDir = tmpDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractedDir, withIntermediateDirectories: true)
        do {
            try FileManager.default.unzipItem(at: zipFileURL, to: extractedDir)
        } catch {
            throw ImportError.zipNotReadable
        }

        // Files aus extractedDir lesen. Wir nutzen `enumerator` damit
        // Wrapper-Folders (z.B. `export-2026-05-29/profile.csv` aus einem
        // Finder-Repack) auch erreicht werden — der enumerator geht tiefer
        // als nur die Top-Level.
        var files: [String: Data] = [:]
        var readTotal: UInt64 = 0
        let enumerator = FileManager.default.enumerator(
            at: extractedDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]   // filter ._* and .DS_Store automatisch
        )
        while let fileURL = enumerator?.nextObject() as? URL {
            let key = fileURL.lastPathComponent
            // Doppelter Schutz gegen macOS-Metadaten — auch wenn
            // .skipsHiddenFiles greift, fangen wir __MACOSX-Folders
            // explizit ab (die werden in iOS' .skipsHiddenFiles nicht
            // immer als hidden erkannt).
            if fileURL.pathComponents.contains("__MACOSX") { continue }
            if key.hasPrefix("._") || key == ".DS_Store" { continue }

            let resourceValues = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard resourceValues?.isRegularFile == true else { continue }

            // Die Angaben im Archiv koennen falsch sein: vor dem Lesen zaehlt
            // die echte Groesse.
            let size = UInt64(resourceValues?.fileSize ?? 0)
            readTotal += size
            guard size <= ImportArchiveCheck.maxFileSize,
                  readTotal <= ImportArchiveCheck.maxTotalSize else {
                throw ImportError.archiveTooLarge
            }

            guard let data = try? Data(contentsOf: fileURL) else {
                throw ImportError.corruptStructure
            }
            files[key] = data
        }

        guard let metaData = files["meta.json"], !metaData.isEmpty else {
            throw ImportError.missingMeta
        }
        guard let meta = try? JSONDecoder().decode(MetaPayload.self, from: metaData) else {
            throw ImportError.corruptStructure
        }
        try Self.validateFormatVersion(meta.formatVersion)

        // 3) Non-Empty-Check. Mindestens EINE CSV-Tabelle im ZIP muss
        //    vorhanden UND non-empty sein — sonst ist nichts zum
        //    Wiederherstellen da.
        //
        // Modul-6-Audit, 2. Durchlauf: eine erste Fassung verlangte das
        // konkret in profile.csv/workouts.csv/plans.csv - das brach mehrere
        // bestehende Roundtrip-Tests (z.B. testMealsAndItemsSurviveExportImportRoundtrip,
        // testCustomExerciseTemplateIDSurvivesExportImportRoundtrip), die ganz
        // legitim NUR Mahlzeiten/Custom-Uebungen/Food-Catalog-Eintraege ohne
        // Profil/Plan/Workout exportieren. Die drei "Anker" sind also KEIN
        // verlaesslicher Indikator dafuer, ob ein Backup ueberhaupt Daten
        // enthaelt - nur die Abwesenheit JEDER Datenzeile in JEDER Tabelle ist
        // das (dieselbe Pruefung, die preview(zipData:) weiter oben ohnehin
        // schon pro Datei durchfuehrt, hier nur als Existenzfrage).
        //
        // Vorher genuegte `data.count > 50` (Byte-Laenge) als "non-empty" -
        // allein die Kopfzeile von profile.csv (41 Spalten) ueberschreitet das
        // schon ohne eine einzige Datenzeile. Ein ZIP, in dem WIRKLICH jede
        // einzelne CSV-Datei nur ihre Kopfzeile enthaelt (z.B. durch eine
        // abgebrochene Export-Erzeugung), bestand die alte Pruefung trotzdem,
        // obwohl es effektiv nichts zum Wiederherstellen enthaelt.
        let hasUsableData = files.contains { name, data in
            guard name.hasSuffix(".csv"),
                  let text = String(data: data, encoding: .utf8),
                  let reader = try? CSVReader(text) else { return false }
            return !reader.rows().isEmpty
        }
        guard hasUsableData else {
            throw ImportError.zipNotReadable
        }

        return (files, meta)
    }

    /// Fuehrt den eigentlichen Import auf bereits validierten Dateien aus.
    /// Getrennt von `extractAndValidate`, damit der Dry-Run dieselbe
    /// Validierung nutzen kann, ohne diesen schreibenden Teil zu beruehren.
    ///
    /// Explizit `@MainActor` — hier wird
    /// `context` (SwiftData) geschrieben, das muss auf dessen Actor bleiben.
    /// `async`, damit `tick(_:_:)` nach jedem Fortschritts-Tick per
    /// `Task.yield()` den Main-Thread kurz freigibt; sonst kommt der
    /// `progressHandler`-Tick zwar an, aber SwiftUI bekommt nie die Chance,
    /// ihn vor dem naechsten (synchronen) Insert-Batch zu rendern — der
    /// Fortschrittsbalken "springt" erst nach komplettem Abschluss.
    @MainActor
    private static func runImport(
        files: [String: Data],
        meta: MetaPayload,
        context: ModelContext,
        strategy: DataImportStrategy,
        progressHandler: (@Sendable (ImportProgress) -> Void)?
    ) async throws -> DataImportResult {

        guard !isImporting else { throw ImportError.alreadyRunning }
        isImporting = true
        defer { isImporting = false }

        // Die "ein einziges save() committet Wipe+Merge atomisch"
        // Garantie unten gilt nur, wenn SwiftData zwischendurch nicht von
        // selbst autosaved — `context` ist der geteilte App-weite
        // mainContext (siehe DataImportView/BackupListView), dessen
        // `autosaveEnabled` standardmaessig `true` ist. Waehrend des
        // gesamten Wipe+Merge-Fensters (mehrsekuendig, 18 `Task.yield()`-
        // Punkte) deaktivieren, damit kein Zwischenstand vor dem finalen
        // Save committet werden kann.
        let wasAutosaveEnabled = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = wasAutosaveEnabled }

        // Offene Aenderungen VOR dem Import sichern, damit der Rollback unten
        // sie nicht verwirft.
        try context.save()
        do {
            return try await mergeImport(
                files: files, meta: meta, context: context,
                strategy: strategy, progressHandler: progressHandler)
        } catch {
            // Sonst bleiben die Loeschungen vorgemerkt, und das naechste
            // Speichern schreibt sie fest.
            context.rollback()
            throw error
        }
    }

    /// Loeschen (bei `.replace`), Einlesen und der abschliessende Save. Laeuft
    /// nur innerhalb von `runImport`, das Sperre, Autosave und Rollback haelt.
    @MainActor
    private static func mergeImport(
        files: [String: Data],
        meta: MetaPayload,
        context: ModelContext,
        strategy: DataImportStrategy,
        progressHandler: (@Sendable (ImportProgress) -> Void)?
    ) async throws -> DataImportResult {

        // Ernaehrungsfilter VOR dem Wipe merken: aeltere Sicherungen haben die
        // Spalten nicht, und Ergaenzen darf die Filter nie lockern.
        let previousFilters = try context.fetch(FetchDescriptor<UserBodyProfile>()).first?.nutritionFilterFields

        // 4) ERST JETZT — nach voll-validiertem ZIP — dürfen wir die
        //    bestehenden Daten anfassen.
        if strategy == .replace {
            // Ergaenzen loescht nichts; beim Ersetzen waere eine fehlende oder unlesbare Tabelle weg.
            switch ReplaceImportPreflight.problem(declaredFiles: meta.files, files: files) {
            case .missingFiles(let names): throw ImportError.incompleteArchive(names)
            case .unreadableFile(let name): throw ImportError.unreadableFile(name)
            case nil: break
            }
            progressHandler?(ImportProgress(phase: "wipe", filesCompleted: 0, filesTotal: 0))
            await Task.yield()
            try wipeAllUserData(context: context)
        }

        var errorBuffer = ErrorBuffer()
        var imported: [String: Int] = [:]
        var skipped:  [String: Int] = [:]

        // idMap: Export-UUID → frisches SwiftData-Objekt.
        var idMap: [String: AnyObject] = [:]

        let allFiles = [
            "profile.csv",
            "settings.csv",
            "gear.csv",
            "custom_exercises.csv",
            "plans.csv",
            "measurements.csv",
            "water_log.csv",
            "periodic_checkins.csv",
            "meals.csv",
            "custom_food_catalog.csv",
            "daily_meal_plans.csv",
            "plan_days.csv",
            "workouts.csv",
            "meal_items.csv",
            "planned_meal_assignments.csv",
            "plan_exercises.csv",
            "workout_sets.csv",
            "personal_records.csv",
        ]
        var completed = 0
        let totalFiles = allFiles.count

        // `async` + `Task.yield()` NACH
        // dem Tick-Signal — gibt dem Main-Thread eine echte Chance, den neuen
        // `importProgress`-Wert zu rendern, bevor der (synchrone) Insert für
        // diese Datei laeuft. Vorher lief alles in einem Zug durch, der
        // Balken aktualisierte sich erst sichtbar nach dem kompletten Import.
        func tick(_ filename: String, _ body: () throws -> Void) async throws {
            progressHandler?(ImportProgress(
                phase: filename,
                filesCompleted: completed,
                filesTotal: totalFiles
            ))
            await Task.yield()
            try body()
            completed += 1
        }

        // 4) PASS 1 — Roots ohne FK-Abhängigkeiten.
        try await tick("profile.csv") {
            if let csv = files["profile.csv"] {
                let (ok, dup, errs) = try importProfile(csv: csv, context: context)
                imported["profile.csv"] = ok; skipped["profile.csv"] = dup
                errorBuffer.append(file: "profile.csv", errors: errs)
                try restoreNutritionFilters(
                    csv: csv, previous: previousFilters,
                    replacing: strategy == .replace, context: context)
            }
        }
        try await tick("gear.csv") {
            if let csv = files["gear.csv"] {
                let (ok, dup, errs) = try importGear(csv: csv, context: context, idMap: &idMap)
                imported["gear.csv"] = ok; skipped["gear.csv"] = dup
                errorBuffer.append(file: "gear.csv", errors: errs)
            }
        }
        try await tick("custom_exercises.csv") {
            if let csv = files["custom_exercises.csv"] {
                let (ok, dup, errs) = try importCustomExercises(csv: csv, context: context, idMap: &idMap)
                imported["custom_exercises.csv"] = ok; skipped["custom_exercises.csv"] = dup
                errorBuffer.append(file: "custom_exercises.csv", errors: errs)
            }
        }
        try await tick("plans.csv") {
            if let csv = files["plans.csv"] {
                let (ok, dup, errs) = try importPlans(csv: csv, context: context, idMap: &idMap)
                imported["plans.csv"] = ok; skipped["plans.csv"] = dup
                errorBuffer.append(file: "plans.csv", errors: errs)
            }
        }
        try await tick("measurements.csv") {
            if let csv = files["measurements.csv"] {
                let (ok, dup, errs) = try importMeasurements(csv: csv, context: context)
                imported["measurements.csv"] = ok; skipped["measurements.csv"] = dup
                errorBuffer.append(file: "measurements.csv", errors: errs)
            }
        }
        try await tick("water_log.csv") {
            if let csv = files["water_log.csv"] {
                let (ok, dup, errs) = try importWaterLog(csv: csv, context: context)
                imported["water_log.csv"] = ok; skipped["water_log.csv"] = dup
                errorBuffer.append(file: "water_log.csv", errors: errs)
            }
        }
        try await tick("periodic_checkins.csv") {
            if let csv = files["periodic_checkins.csv"] {
                let (ok, dup, errs) = try importPeriodicCheckIns(csv: csv, context: context)
                imported["periodic_checkins.csv"] = ok; skipped["periodic_checkins.csv"] = dup
                errorBuffer.append(file: "periodic_checkins.csv", errors: errs)
            }
        }
        try await tick("meals.csv") {
            if let csv = files["meals.csv"] {
                let (ok, dup, errs) = try importMeals(csv: csv, context: context, idMap: &idMap)
                imported["meals.csv"] = ok; skipped["meals.csv"] = dup
                errorBuffer.append(file: "meals.csv", errors: errs)
            }
        }

        try await tick("custom_food_catalog.csv") {
            if let csv = files["custom_food_catalog.csv"] {
                let (ok, dup, errs) = try importCustomFoodCatalog(csv: csv, context: context)
                imported["custom_food_catalog.csv"] = ok; skipped["custom_food_catalog.csv"] = dup
                errorBuffer.append(file: "custom_food_catalog.csv", errors: errs)
            }
        }
        try await tick("daily_meal_plans.csv") {
            if let csv = files["daily_meal_plans.csv"] {
                let (ok, dup, errs) = try importDailyMealPlans(csv: csv, context: context, idMap: &idMap)
                imported["daily_meal_plans.csv"] = ok; skipped["daily_meal_plans.csv"] = dup
                errorBuffer.append(file: "daily_meal_plans.csv", errors: errs)
            }
        }

        // 5) PASS 2 — Objekte mit FKs in Pass-1.
        try await tick("plan_days.csv") {
            if let csv = files["plan_days.csv"] {
                let (ok, dup, errs) = try importPlanDays(csv: csv, context: context, idMap: &idMap)
                imported["plan_days.csv"] = ok; skipped["plan_days.csv"] = dup
                errorBuffer.append(file: "plan_days.csv", errors: errs)
            }
        }
        try await tick("workouts.csv") {
            if let csv = files["workouts.csv"] {
                let (ok, dup, errs) = try importWorkouts(csv: csv, context: context, idMap: &idMap)
                imported["workouts.csv"] = ok; skipped["workouts.csv"] = dup
                errorBuffer.append(file: "workouts.csv", errors: errs)
            }
        }
        try await tick("meal_items.csv") {
            if let csv = files["meal_items.csv"] {
                let (ok, dup, errs) = try importMealItems(csv: csv, context: context, idMap: idMap)
                imported["meal_items.csv"] = ok; skipped["meal_items.csv"] = dup
                errorBuffer.append(file: "meal_items.csv", errors: errs)
            }
        }
        try await tick("planned_meal_assignments.csv") {
            if let csv = files["planned_meal_assignments.csv"] {
                let (ok, dup, errs) = importPlannedMealAssignments(csv: csv, context: context, idMap: idMap)
                imported["planned_meal_assignments.csv"] = ok; skipped["planned_meal_assignments.csv"] = dup
                errorBuffer.append(file: "planned_meal_assignments.csv", errors: errs)
            }
        }

        // 6) PASS 3 — Children mit FKs in Pass-2.
        try await tick("plan_exercises.csv") {
            if let csv = files["plan_exercises.csv"] {
                let (ok, dup, errs) = try importPlanExercises(csv: csv, context: context, idMap: &idMap)
                imported["plan_exercises.csv"] = ok; skipped["plan_exercises.csv"] = dup
                errorBuffer.append(file: "plan_exercises.csv", errors: errs)
            }
        }
        try await tick("workout_sets.csv") {
            if let csv = files["workout_sets.csv"] {
                let (ok, dup, errs) = try importLogs(csv: csv, context: context, idMap: idMap)
                imported["workout_sets.csv"] = ok; skipped["workout_sets.csv"] = dup
                errorBuffer.append(file: "workout_sets.csv", errors: errs)
            }
        }
        try await tick("personal_records.csv") {
            if let csv = files["personal_records.csv"] {
                let (ok, dup, errs) = try importPRs(csv: csv, context: context, idMap: idMap)
                imported["personal_records.csv"] = ok; skipped["personal_records.csv"] = dup
                errorBuffer.append(file: "personal_records.csv", errors: errs)
            }
        }

        // Eine abgelehnte Profilzeile liesse nach dem Ersetzen kein Profil zurueck: abbrechen, `runImport` rollt zurueck.
        if strategy == .replace,
           ReplaceImportPreflight.profileWasLost(
               profileCSV: files["profile.csv"], importedProfiles: imported["profile.csv"] ?? 0) {
            throw ImportError.rejectedProfile
        }

        // Die Katalog-IDs sind je Installation andere: Verweise aus der Sicherung, die ins Leere zeigen, ueber den
        // Namen neu knuepfen (Review DA-01). Vor `commit`, damit es Teil desselben Speicherns ist.
        ExerciseTemplateIDBackfill.relink(in: context)

        progressHandler?(ImportProgress(phase: "save", filesCompleted: totalFiles, filesTotal: totalFiles))
        await Task.yield()

        // 7) Persist all changes atomically — committet bei `.replace` den
        // Wipe (Schritt 4 oben) UND den Merge in einem einzigen Save: schlug
        // irgendetwas dazwischen fehl, ist das hier der einzige Punkt, an dem
        // ueberhaupt etwas dauerhaft wird.
        try commit(context)

        // `settings.csv` ERST NACH dem SwiftData-Save
        // anwenden, nicht als Tick Nr. 2 von 16 wie zuvor. `SettingsPortability.
        // apply` schreibt sofort und ungepuffert in UserDefaults - lief das
        // vorher, waeren Reminder-/Einheiten-/Theme-Praeferenzen bereits
        // dauerhaft auf den Backup-Stand umgeschrieben, selbst wenn der
        // SwiftData-Teil (Workouts, Plaene) wegen eines spaeteren Fehlers
        // (z.B. `context.save()` selbst) unveraendert auf dem alten Stand
        // bleibt - ein inkonsistenter Mischzustand. `importSettings` haengt
        // an keinem `idMap`/`context`, die Reihenfolge relativ zu den
        // uebrigen 17 Dateien ist beliebig.
        try await tick("settings.csv") {
            if let csv = files["settings.csv"] {
                // App-Einstellungen (Reminder, kg/lbs, Theme, ...).
                // Whitelist-gefiltert in SettingsPortability — unbekannte
                // Keys landen im skipped-Counter, nie in UserDefaults.
                let (ok, dup, errs) = importSettings(csv: csv)
                imported["settings.csv"] = ok; skipped["settings.csv"] = dup
                errorBuffer.append(file: "settings.csv", errors: errs)
            }
        }

        let errorsCSV: Data? = errorBuffer.totalCount > 0 ? errorBuffer.toCSV() : nil

        return DataImportResult(
            formatVersion: meta.formatVersion,
            exportedAt: meta.exportedAt,
            imported: imported,
            skipped:  skipped,
            errorRows: errorBuffer.totalCount,
            errorsCSV: errorsCSV
        )
    }


    // MARK: - Replace-Strategie: kompletter Wipe vor dem Merge

    /// Löscht ALLE User-Daten in deletion-rule-konformer Reihenfolge —
    /// gleiches Pattern wie `SettingsView.resetApp`, aber explizit ohne
    /// die System-Library-Templates (`isCustom == false`). Diese werden
    /// vom `LibrarySeeder` beim nächsten App-Start ohnehin neu geseedet;
    /// löschen würde nur die Custom-Eintragsdaten und User-Renames der
    /// System-Lifts beeinflussen, was wir nicht wollen.
    ///
    /// Die 10 Typen, deren
    /// Loeschumfang mit `SettingsView.resetApp` identisch ist, kommen jetzt
    /// aus der gemeinsamen `UserDataWipe.deleteSharedUserData` — nur
    /// `ExerciseTemplate` bleibt hier (Custom-only-Filter unterscheidet sich
    /// tatsaechlich vom reset-spezifischen Alle-loeschen-und-reseeden).
    ///
    /// Save passiert NICHT hier — der eigentliche Import sammelt seine
    /// Inserts an und ruft am Ende ein einziges `save()`, das den Wipe und
    /// den Merge atomisch committet (siehe Call-Site in `runImport`).
    private static func wipeAllUserData(context: ModelContext) throws {
        try UserDataWipe.deleteSharedUserData(in: context)
        // Nur Custom-Templates wegräumen — System-Library kommt vom Seeder.
        let customTemplates = try context.fetch(FetchDescriptor<ExerciseTemplate>())
            .filter { $0.isCustom }
        for t in customTemplates { context.delete(t) }
    }

    // MARK: - Format version check

    private static func validateFormatVersion(_ version: String) throws {
        // "1.0.0" → major == 1
        let parts = version.split(separator: ".")
        guard let majorString = parts.first, let major = Int(majorString) else {
            throw ImportError.unsupportedFormatVersion(version)
        }
        guard major == Self.supportedMajorVersion else {
            throw ImportError.unsupportedFormatVersion(version)
        }
    }

    // MARK: - Meta payload

    private struct MetaPayload: Decodable {
        let formatVersion: String
        let exportedAt: String
        let appVersion: String
        let files: [String]?
    }

    // MARK: - Errors

    public enum ImportError: Error, LocalizedError {
        case zipNotReadable
        case missingMeta
        case unsupportedFormatVersion(String)
        /// meta.json ist vorhanden, aber nicht decodierbar (truncated/falsch
        /// typisiert), oder eine entpackte Datei ist nicht lesbar — beides
        /// strukturelle Archiv-Schaeden jenseits von "meta.json fehlt ganz".
        case corruptStructure
        /// Ein anderer Import laeuft noch.
        case alreadyRunning
        /// Ersetzen abgebrochen: in meta.json genannte Dateien fehlen.
        case incompleteArchive([String])
        /// Ersetzen abgebrochen: eine Tabelle ist nicht lesbar.
        case unreadableFile(String)
        /// Ersetzen abgebrochen: die Profilzeile wurde abgelehnt.
        case rejectedProfile
        /// Entpackt groesser als `ImportArchiveCheck` erlaubt.
        case archiveTooLarge
        /// Zwei Eintraege mit demselben Dateinamen.
        case duplicateFile(String)

        // Hartcodierte deutsche Strings ersetzt. `DeltiqData`
        // hat kein Resource-Bundle (siehe Package.swift) und kann nicht
        // lokalisieren — dieselbe Begruendung wie bei `ImportProgress.phase`
        // oben: der Service bleibt sprachfest, die UI uebersetzt. Englisch als
        // Fallback (analog `CSVReadError.errorDescription`), damit ein
        // direkter `.localizedDescription`-Aufruf nie wieder deutschen Text an
        // EN/TR-Nutzer zeigt. Die eigentliche Lokalisierung passiert in
        // DeltiqUI ueber `Error.localizedImportMessage` (DataImportView.swift).
        public var errorDescription: String? {
            switch self {
            case .zipNotReadable:
                return "The archive could not be read — corrupted ZIP file?"
            case .missingMeta:
                return "The archive does not contain a meta.json — wrong format?"
            case .unsupportedFormatVersion(let v):
                return "Format version \(v) is not supported by this app version."
            case .corruptStructure:
                return "The archive's contents are corrupted and could not be read."
            case .alreadyRunning:
                return "Another import is still running."
            case .incompleteArchive(let names):
                return "The backup is incomplete, nothing was changed. Missing: \(names.joined(separator: ", "))"
            case .unreadableFile(let name):
                return "\(name) could not be read, nothing was changed."
            case .rejectedProfile:
                return "The profile in the backup is invalid, nothing was changed."
            case .archiveTooLarge:
                return "The archive is too large for a backup of this app, nothing was changed."
            case .duplicateFile(let name):
                return "The archive contains \(name) more than once, nothing was changed."
            }
        }
    }

    // MARK: - Error buffer

    private struct RowError {
        let line: Int
        let reason: String
    }

    private struct ErrorBuffer {
        private(set) var totalCount: Int = 0
        private var rows: [(String, RowError)] = []

        mutating func append(file: String, errors: [RowError]) {
            for e in errors {
                rows.append((file, e))
            }
            totalCount += errors.count
        }

        func toCSV() -> Data {
            var w = CSVWriter(headers: ["file", "line", "reason"])
            for (file, err) in rows {
                w.appendRow([file, String(err.line), err.reason])
            }
            return w.data()
        }
    }

    // MARK: - Pass 1: Profile

    private static func importProfile(csv: Data, context: ModelContext) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        // Profil ist ein Singleton — "append" macht keinen Sinn,
        // ein Restore SOLL die Profil-Präferenzen (Dashboard-Layout, Ziele,
        // Vorname, Coaching-Ton, Equipment) zurückbringen. Vorher wurde der
        // Import komplett geskippt wenn schon ein Profil existierte (z.B.
        // nach Neu-Onboarding) — Folge: Dashboard-Einordnung + Settings aus
        // dem Backup gingen verloren. Jetzt: existierendes Profil wird
        // IN-PLACE mit den Backup-Werten überschrieben (kein Duplikat, keine
        // verwaisten Relationships). Gibt es noch kein Profil → frisch
        // inserten wie bisher.
        let existing = try context.fetch(FetchDescriptor<UserBodyProfile>())
        let target = existing.first
        let headerSet = Set(reader.headers)

        var errors: [RowError] = []
        var imported = 0

        for row in reader.rows() {
            guard let birthDate = row.date("birth_date"),
                  let height = row.double("height_cm") else {
                errors.append(.init(line: row.lineNumber, reason: "missing birth_date or height_cm"))
                continue
            }
            // Ein zukuenftiges oder >125 Jahre altes birth_date
            // parst erfolgreich, ist aber nicht plausibel — ohne diese Pruefung
            // landete es unveraendert in UserBodyProfile.birthDate und liess
            // `ageYears` negativ werden (siehe UserBodyProfile.isPlausibleBirthDate).
            guard UserBodyProfile.isPlausibleBirthDate(birthDate) else {
                errors.append(.init(line: row.lineNumber, reason: "birth_date out of plausible range"))
                continue
            }
            // Dieselbe Plausibilitaetsgrenze wie Onboarding/
            // BodyDataEditorView (100...250 cm) — ein kaputter/manipulierter
            // Wert durfte sonst unveraendert in heightCm landen und BMI/BMR/
            // FFMI/Koerperfett-% auf absurde Groessenordnungen verzerren.
            guard (100...250).contains(height) else {
                errors.append(.init(line: row.lineNumber, reason: "height_cm out of plausible range"))
                continue
            }
            guard let profileEnum = BodyFormulaProfile(rawValue: row["profile"]),
                  let envEnum = EnvironmentType(rawValue: row["environment"]) else {
                errors.append(.init(line: row.lineNumber, reason: "invalid profile or environment"))
                continue
            }
            // Ein negativer/nicht-endlicher Wert wurde bisher
            // klaglos uebernommen und erschien als Goal-Linie unterhalb der
            // Chart-Achse (derselbe Bug, den BodyDataEditorView fuer den
            // manuellen Editier-Pfad im "Modul-6-Audit" bereits gefixt hat) —
            // hier als "kein Ziel gesetzt" statt als kaputter Wert behandelt.
            let goalWeight = row.double("goal_weight_kg").flatMap { $0.isFinite && $0 > 0 ? $0.rounded(toDecimals: 2) : nil }

            let p = target ?? UserBodyProfile(
                birthDate: birthDate,
                heightCm: height,
                profile: profileEnum,
                goalWeightKg: goalWeight,
                environment: envEnum
            )
            // Bei einem existierenden Profil die Kern-Felder explizit
            // überschreiben (der Init oben läuft dann nicht).
            if target != nil {
                p.birthDate = birthDate
                p.heightCm = height
                p.profile = profileEnum
                // Bringt die Sicherung eine Geraeteliste mit, gehoert sie zum Ort aus der Sicherung: die des bisherigen
                // Orts vorher ablegen. Ohne die Spalten bleibt die vorhandene Liste, wie sie ist.
                if headerSet.contains("equipment_available_items") {
                    p.switchTrainingLocation(to: envEnum)
                } else {
                    p.environment = envEnum
                }
            }

            // Aeltere Sicherungen kennen manche Spalten noch nicht. Nur
            // uebernehmen, was die Datei wirklich enthaelt, sonst ersetzt sie
            // vorhandene Werte durch leer oder Default. Ein vorhandenes, aber
            // leeres Feld ist dagegen ein echter Wert ("nichts gesetzt",
            // "alles ausgeblendet") und wird uebernommen.
            func apply(_ column: String, _ update: () -> Void) {
                if headerSet.contains(column) { update() }
            }
            apply("goal_weight_kg") { p.goalWeightKg = goalWeight }
            apply("first_name") { p.firstName = row.optionalString("first_name") }
            apply("coaching_tone") { p.coachingToneRaw = row.optionalString("coaching_tone") ?? CoachingTone.analytical.rawValue }
            apply("training_goal") { p.trainingGoalRaw = row.optionalString("training_goal") ?? TrainingGoal.hybrid.rawValue }
            apply("equipment_preferences") { p.equipmentPreferencesRaw = splitMulti(row["equipment_preferences"]) }
            apply("equipment_available_items") { p.equipmentAvailableItemsRaw = splitMulti(row["equipment_available_items"]) }
            apply("equipment_unavailable_items") { p.equipmentUnavailableItemsRaw = splitMulti(row["equipment_unavailable_items"]) }
            apply("equipment_item_counts") { p.equipmentItemCountsRaw = splitMulti(row["equipment_item_counts"]) }
            apply("equipment_unknown_items") { p.equipmentUnknownItemsRaw = splitMulti(row["equipment_unknown_items"]) }
            apply("equipment_profile_confirmed_complete") { p.equipmentProfileConfirmedComplete = row.bool("equipment_profile_confirmed_complete") ?? false }
            // Nur die Orte ersetzen, die die Sicherung nennt: die oben abgelegte Liste soll stehen bleiben.
            apply("equipment_by_location") { p.equipmentByLocationRaw = StoredLocationEquipment.merged(p.equipmentByLocationRaw, with: splitMulti(row["equipment_by_location"])) }
            apply("dashboard_widgets") { p.activeDashboardWidgetsRaw = splitMulti(row["dashboard_widgets"]) }
            apply("hero_metric_slots") { p.heroMetricSlotsRaw = splitMulti(row["hero_metric_slots"]) }
            apply("weekly_workout_goal") { p.weeklyWorkoutGoal = min(7, max(1, row.int("weekly_workout_goal") ?? 1)) }

            apply("experience_track") { p.experienceTrackRaw = row.optionalString("experience_track") }
            apply("training_focus") { p.trainingFocusRaw = row.optionalString("training_focus") }

            apply("baseline_date") { p.baselineDate = row.date("baseline_date") }
            apply("baseline_source") { p.baselineSourceRaw = row.optionalString("baseline_source") }
            apply("baseline_safety_status") { p.baselineSafetyStatusRaw = row.optionalString("baseline_safety_status") }
            apply("baseline_version") { p.baselineVersion = row.int("baseline_version") }
            apply("baseline_push_up_variant") { p.baselinePushUpVariantRaw = row.optionalString("baseline_push_up_variant") }
            apply("baseline_push_up_clean_reps") { p.baselinePushUpCleanReps = row.int("baseline_push_up_clean_reps") }
            apply("baseline_chair_squat_clean_reps") { p.baselineChairSquatCleanReps = row.int("baseline_chair_squat_clean_reps") }
            apply("baseline_chair_squat_duration_seconds") { p.baselineChairSquatDurationSeconds = row.int("baseline_chair_squat_duration_seconds") }
            apply("baseline_pull_variant") { p.baselinePullVariantRaw = row.optionalString("baseline_pull_variant") }
            apply("baseline_pull_clean_reps") { p.baselinePullCleanReps = row.int("baseline_pull_clean_reps") }
            apply("baseline_pull_load_kg") { p.baselinePullLoadKg = row.double("baseline_pull_load_kg") }
            apply("baseline_pull_rir") { p.baselinePullRir = row.double("baseline_pull_rir") }
            apply("baseline_plank_seconds") { p.baselinePlankSeconds = row.int("baseline_plank_seconds") }
            apply("baseline_cardio_answer") { p.baselineCardioAnswerRaw = row.optionalString("baseline_cardio_answer") }
            apply("baseline_push_self_assessment") { p.baselinePushSelfAssessmentRaw = row.optionalString("baseline_push_self_assessment") }
            apply("baseline_legs_self_assessment") { p.baselineLegsSelfAssessmentRaw = row.optionalString("baseline_legs_self_assessment") }
            apply("baseline_pull_self_assessment") { p.baselinePullSelfAssessmentRaw = row.optionalString("baseline_pull_self_assessment") }
            apply("baseline_desired_first_week_intensity") { p.baselineDesiredFirstWeekIntensityRaw = row.optionalString("baseline_desired_first_week_intensity") }

            apply("daily_calorie_goal_kcal") { p.dailyCalorieGoalKcal = row.int("daily_calorie_goal_kcal").flatMap { $0 >= 0 ? $0 : nil } }
            apply("daily_protein_goal_g") { p.dailyProteinGoalG = row.double("daily_protein_goal_g").flatMap { $0 >= 0 ? $0 : nil } }
            apply("daily_carb_goal_g") { p.dailyCarbGoalG = row.double("daily_carb_goal_g").flatMap { $0 >= 0 ? $0 : nil } }
            apply("daily_fat_goal_g") { p.dailyFatGoalG = row.double("daily_fat_goal_g").flatMap { $0 >= 0 ? $0 : nil } }

            if target == nil {
                context.insert(p)
            }
            imported += 1
            // Nur die erste Profil-Zeile verarbeiten — Singleton.
            break
        }
        return (imported, 0, errors)
    }

    /// Setzt die Ernaehrungsfilter nach `importProfile` (erste Profil-Zeile, kein eigenes `save()`).
    private static func restoreNutritionFilters(
        csv: Data,
        previous: NutritionFilterFields?,
        replacing: Bool,
        context: ModelContext
    ) throws {
        let text = String(data: csv, encoding: .utf8) ?? ""
        guard let row = (try? CSVReader(text))?.rows().first,
              let profile = try context.fetch(FetchDescriptor<UserBodyProfile>()).first else { return }
        profile.nutritionFilterFields = NutritionFilterFields.afterImport(
            previous: previous, row: row, replacing: replacing)
    }

    // MARK: - Pass 1: Settings

    /// Wendet die Whitelist-Settings aus settings.csv an. Kein FK, kein
    /// SwiftData — reine UserDefaults-Anwendung. (applied, skipped).
    private static func importSettings(csv: Data) -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        guard let reader = try? CSVReader(text) else {
            return (0, 0, [RowError(line: 0, reason: "settings.csv konnte nicht gelesen werden (Encoding/Parse-Fehler)")])
        }
        let rows = reader.rows().compactMap { row -> (key: String, value: String)? in
            let key = row["key"]
            guard !key.isEmpty else { return nil }
            return (key, row["value"])
        }
        let result = SettingsPortability.apply(rows)
        return (result.applied, result.skipped, [])
    }

    // MARK: - Pass 1: Gear

    private static func importGear(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        let existing = try context.fetch(FetchDescriptor<Gear>())
        var existingIndex: [String: Gear] = [:]
        for g in existing {
            existingIndex[Self.gearKey(name: g.name, type: g.type.rawValue)] = g
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            let exportID = row["id"]
            let name = row.optionalString("name") ?? ""
            guard !name.isEmpty,
                  let type = GearType(rawValue: row["type"]) else {
                errors.append(.init(line: row.lineNumber, reason: "missing or invalid name/type"))
                continue
            }
            let key = Self.gearKey(name: name, type: type.rawValue)
            if let dup = existingIndex[key] {
                // Bestehendes Gear referenzieren, damit Sessions auf das
                // korrekte SwiftData-Objekt zeigen.
                if !exportID.isEmpty { idMap[exportID] = dup }
                skipped += 1
                continue
            }
            let g = Gear(
                name: name,
                type: type,
                maxDistanceKm: row.double("max_distance_km") ?? 800,
                currentDistanceKm: row.double("current_distance_km") ?? 0,
                isActive: optionalSkippableBool(row, "is_active") ?? true,
                createdAt: row.date("created_at_utc") ?? Date()
            )
            context.insert(g)
            existingIndex[key] = g
            if !exportID.isEmpty { idMap[exportID] = g }
            imported += 1
        }
        return (imported, skipped, errors)
    }

    private static func gearKey(name: String, type: String) -> String {
        "\(name.lowercased())|\(type)"
    }

    // MARK: - Pass 1: Custom Exercises

    private static func importCustomExercises(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        // Dedup-Index: alle ExerciseTemplates (system + custom) — wenn der
        // User eine eigene Übung "Squat Variante" hat und das ZIP auch eine
        // bringt, soll nur eine existieren.
        let existing = try context.fetch(FetchDescriptor<ExerciseTemplate>())
        var existingIndex: [String: ExerciseTemplate] = [:]
        var existingByID: [UUID: ExerciseTemplate] = [:]
        for t in existing {
            existingIndex[t.name.lowercased()] = t
            existingByID[t.id] = t
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0
        // Ueber die ID gilt nur der Bestand von vor diesem Lauf als Dublette.
        var insertedIDs: Set<UUID> = []
        // Steht eine ID mehrfach in der Datei (vom alten Import verdoppelt),
        // sagt sie allein nicht, welche Uebung gemeint ist.
        let rows = reader.rows()
        var seenIDs: Set<String> = []
        var sharedIDs: Set<String> = []
        for row in rows {
            guard let id = row.optionalString("template_id") else { continue }
            if !seenIDs.insert(id).inserted { sharedIDs.insert(id) }
        }

        for row in rows {
            let exportID = row["id"]
            // Die stabile Vorlagen-ID,
            // getrennt von der obigen Export-Lauf-lokalen `exportID`. `nil`
            // bei einem Backup von vor dieser Phase (Spalte fehlt) — dann
            // bleibt die neue Vorlage ohne wiederhergestellte ID (bekommt
            // beim Insert unten per Default eine frische).
            let templateIDString = row.optionalString("template_id")
            let name = ExerciseLegacyNames.canonicalName(for: row.optionalString("name") ?? "")
            guard !name.isEmpty,
                  let equipment = Equipment(rawValue: row["equipment"]),
                  let muscle = MuscleGroup(rawValue: row["primary_muscle"]) else {
                errors.append(.init(line: row.lineNumber, reason: "missing or invalid name/equipment/primary_muscle"))
                continue
            }
            // Zuerst ueber die stabile ID, dann ueber den Namen: eine seit dem
            // Export umbenannte Uebung darf keine zweite Vorlage mit derselben
            // ID ergeben (Audit S2-03, die Trophaeenwand stuerzte daran ab).
            let templateID = templateIDString.flatMap(UUID.init(uuidString:))
            let holder = templateID.flatMap { existingByID[$0] }
            let isShared = templateIDString.map { sharedIDs.contains($0) } ?? false
            let idMatch = isShared && holder?.name.lowercased() != name.lowercased() ? nil : holder
            if let dup = idMatch ?? existingIndex[name.lowercased()] {
                if !exportID.isEmpty { idMap[exportID] = dup }
                // Dedup-Fall: die bereits vorhandene Vorlage behaelt IHRE
                // eigene ID — die importierte `template_id` wird trotzdem auf
                // sie gemappt, damit exercise_template_id-Spalten weiter
                // unten (Exercise/ExerciseLog/PersonalRecordEntry) korrekt
                // auf die wiederverwendete Vorlage aufloesen.
                // Haelt der Bestand die ID, bleiben die Verweise bei ihm. Sonst
                // nimmt ein Namenstreffer einer angelegten Uebung die ID nicht weg.
                if let templateIDString, dup.id == templateID || (holder == nil && idMap[templateIDString] == nil) {
                    idMap[templateIDString] = dup
                }
                skipped += 1
                continue
            }
            guard let difficulty = DifficultyLevel(rawValue: row["difficulty_level"]),
                  let recovery = ExerciseRecoveryClass(rawValue: row["recovery_class"]) else {
                errors.append(.init(line: row.lineNumber, reason: "invalid difficulty_level or recovery_class"))
                continue
            }
            // Dieselbe ID zweimal, in der Datei oder schon im Bestand: beide
            // behalten, die neue mit eigener ID.
            let freeID = templateID.flatMap { holder != nil || insertedIDs.contains($0) ? nil : $0 }
            let t = ExerciseTemplate(
                id: freeID ?? UUID(),
                name: name,
                equipment: equipment,
                primaryMuscle: muscle,
                isCustom: optionalSkippableBool(row, "is_custom") ?? true,
                difficultyLevel: difficulty,
                isSystemCompound: row.bool("is_system_compound") ?? false,
                isTimeBased: row.bool("is_time_based") ?? false,
                isCardio: row.bool("is_cardio") ?? false,
                systemicFatigueFactor: row.double("systemic_fatigue_factor") ?? 0.35,
                localMuscleDamageFactor: row.double("local_muscle_damage_factor") ?? 0.35,
                cnsDemandFactor: row.double("cns_demand_factor") ?? 0.25,
                axialLoadFactor: row.double("axial_load_factor") ?? 0.20,
                technicalComplexityFactor: row.double("technical_complexity_factor") ?? 0.30,
                recoveryClass: recovery,
                localizationKey: row.optionalString("localization_key"),
                isSystemProvided: row.bool("is_system_provided") ?? false
            )
            // Eigene Medien: nur Verweise, die die App selbst erzeugt haben
            // kann. Die Dateien liegen nicht im Backup; auf demselben Geraet
            // passt der Verweis wieder, sonst zeigt die UI kein Medium.
            if let filename = row.optionalString("custom_media_filename"),
               CustomExerciseMediaRules.isValidFilename(filename) {
                t.customMediaFilename = filename
            }
            if let link = row.optionalString("custom_youtube_url"),
               CustomExerciseMediaRules.isSupportedYouTubeURL(link) {
                t.customYouTubeURL = link
            }
            context.insert(t)
            existingIndex[name.lowercased()] = t
            insertedIDs.insert(t.id)
            if !exportID.isEmpty { idMap[exportID] = t }
            if let templateIDString, freeID != nil || (holder == nil && idMap[templateIDString] == nil) {
                idMap[templateIDString] = t
            }
            imported += 1
        }
        return (imported, skipped, errors)
    }

    // MARK: - Pass 1: Plans

    private static func importPlans(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        var errors: [RowError] = []
        var imported = 0

        // DEL-192 wollte, dass nach einem Restore GENAU der Backup-Plan aktiv
        // ist: dazu wurden vorher alle bestehenden aktiven Plaene deaktiviert.
        //
        // DEL-225 ersetzt das durch eine Regel, die keinen Bestand anfasst:
        // der aktive Zustand aus dem Backup wird nur uebernommen, wenn
        // aktuell KEIN Plan aktiv ist.
        //   * Restore (`replace`): die Datenbank ist vorher gewischt, es gibt
        //     keinen aktiven Plan → Backup-Zustand gilt, wie von DEL-192
        //     gewuenscht.
        //   * Import in eine frische Installation: dito.
        //   * Ergaenzender Import (`appendOnly`) bei laufendem Training: der
        //     eigene aktive Plan bleibt aktiv, der importierte kommt inaktiv
        //     an und kann bewusst uebernommen werden. Vorher schaltete ein
        //     beliebiges fremdes Backup den laufenden Plan des Users still um.
        //
        // Nebeneffekt, den die alte Fassung nicht abdeckte: enthaelt das
        // Backup MEHRERE aktive Plaene, wird nur der erste aktiv — sonst
        // haette der User danach zwei "aktive" Plaene.
        let existingPlans = try context.fetch(FetchDescriptor<TrainingPlan>())
        var mayActivate = !existingPlans.contains(where: \.isActive)

        for row in reader.rows() {
            let exportID = row["id"]
            let name = row.optionalString("name") ?? ""
            guard !name.isEmpty, let env = EnvironmentType(rawValue: row["target_environment"]) else {
                errors.append(.init(line: row.lineNumber, reason: "missing name or invalid target_environment"))
                continue
            }

            let plan = TrainingPlan(
                name: name,
                customName: row.optionalString("custom_name"),
                programType: row["program_type"],
                descriptionText: row["description"],
                weeks: row.int("weeks") ?? 12,
                isActive: mayActivate && (row.bool("is_active") ?? false),
                targetEnvironment: env,
                isTemplate: row.bool("is_template") ?? false,
                localizationKey: row.optionalString("localization_key")
            )
            if let override = row.double("progression_target_rir_override") {
                plan.progressionTargetRIROverride = Float(override)
            }
            // Additive Spalte, siehe DataExportService.buildPlans.
            // Aeltere ZIPs ohne die Spalte -> nil, "neu rechnen" bleibt fuer sie
            // einfach deaktiviert (unveraendertes Verhalten von vorher), statt
            // dass diese Zeile crasht oder eine leere Zeichenkette als "echtes"
            // JSON missversteht.
            if let raw = row.optionalString("generator_input_raw") {
                plan.generatorInputRaw = raw
            }
            // Handoff "Lauf-Coaching - Machbarkeits-Check": additive Spalte,
            // gleiches Prinzip wie generator_input_raw - aeltere ZIPs ohne die
            // Spalte fallen auf den Default `.manual` zurueck statt zu
            // crashen.
            plan.generationSourceRaw = row.optionalString("generation_source") ?? GenerationSource.manual.rawValue
            // Additive Spalte, siehe DataExportService.buildPlans.
            // Explizit ueberschreiben statt dem Init-Default zu vertrauen —
            // dessen Auto-"jetzt"-Stempel (greift, wenn `isActive == true`
            // und kein `activatedAt` explizit uebergeben wurde) waere hier
            // falsch: ein importierter Plan kann laut Backup laengst vorher
            // aktiviert worden sein. Fehlt die Spalte (Backup von vor P6.1)
            // oder ist sie leer, bleibt es bewusst `nil` ("unbekannt"), nie
            // ein erfundenes historisches Datum.
            plan.activatedAt = row.date("activated_at_utc")
            // Additive Spalten, siehe DataExportService.buildPlans.
            // Fehlen sie (Backup von vor P7.3) oder sind sie leer, bleibt es
            // bewusst `nil` — "noch nie abgeschlossen" bzw. kein
            // Beobachtungs-Fallback, NIE ein erfundenes Datum/Ergebnis.
            plan.reviewCompletedAt = row.date("review_completed_at_utc")
            plan.reviewDecisionRaw = row.optionalString("review_decision")
            plan.reviewObservationStartedAt = row.date("review_observation_started_at_utc")
            // P8 Stufe 3: additive Spalte, siehe DataExportService.buildPlans.
            // Fehlt sie (Backup von vor diesem Feld) oder ist sie leer,
            // bleibt es bewusst `nil` — die drei Altfelder oben bleiben dann
            // die einzige bekannte Historie (siehe
            // `FourWeekReviewDueStatus.history(for:)`), NIE eine erfundene
            // Blockhistorie.
            plan.blockReviewHistoryJSON = row.optionalString("block_review_history_json")
            // Sobald ein Plan aktiv gesetzt wurde, darf kein weiterer
            // folgen — ein Backup mit mehreren aktiven Plaenen soll nicht in
            // zwei gleichzeitig aktiven Plaenen resultieren.
            if plan.isActive { mayActivate = false }
            context.insert(plan)
            if !exportID.isEmpty { idMap[exportID] = plan }
            imported += 1
        }
        return (imported, 0, errors)
    }

    // MARK: - Pass 1: Measurements

    private static func importMeasurements(csv: Data, context: ModelContext) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        // Dedup-Index: (date.timeIntervalSince1970 rounded to second, weightKg×100)
        // — so überleben Floating-Wackler im Sub-mg-Bereich.
        let existing = try context.fetch(FetchDescriptor<BodyMeasurement>())
        var dupSet = Set<String>()
        for m in existing {
            dupSet.insert(Self.measurementKey(date: m.date, weightKg: m.weightKg))
            // Der Export schneidet auf zwei Stellen ab, ein in lbs getippter Wert liegt genauer im Bestand
            // (155 lbs = 70.30676 kg). Auch die abgeschnittene Fassung gilt als dieselbe Messung.
            dupSet.insert(Self.measurementKey(date: m.date, weightKg: m.weightKg.truncated(to: 2)))
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            guard let date = row.date("date_utc"),
                  // Fix "70,050003"-Bug: aeltere Exports koennen noch einen
                  // ungerundeten Wert enthalten — beim Import runden statt
                  // die Verunreinigung weiterzutragen (fliesst auch in den
                  // Dedup-Key ein, der bleibt dadurch konsistent).
                  let weight = row.double("weight_kg")?.rounded(toDecimals: 2), weight > 0, weight <= 1000 else {
                errors.append(.init(line: row.lineNumber, reason: "missing date_utc or invalid weight_kg"))
                continue
            }
            let key = Self.measurementKey(date: date, weightKg: weight)
            if dupSet.contains(key) {
                skipped += 1
                continue
            }
            let m = BodyMeasurement(
                date: date,
                ageYearsAtMeasurement: row.int("age_years_at_measurement") ?? 0,
                weightKg: weight,
                neckCm: row.double("neck_cm"),
                waistCm: row.double("waist_cm"),
                hipCm: row.double("hip_cm"),
                shoulderCm: row.double("shoulder_cm"),
                chestCm: row.double("chest_cm"),
                upperArmCm: row.double("upper_arm_cm"),
                thighCm: row.double("thigh_cm"),
                calfCm: row.double("calf_cm"),
                upperArmLeftCm: row.double("upper_arm_left_cm"),
                upperArmRightCm: row.double("upper_arm_right_cm"),
                thighLeftCm: row.double("thigh_left_cm"),
                thighRightCm: row.double("thigh_right_cm"),
                bmi: row.double("bmi"),
                navyBodyFatPct: row.double("navy_body_fat_pct"),
                deurenbergBodyFatPct: row.double("deurenberg_body_fat_pct"),
                selectedBodyFatPct: row.double("selected_body_fat_pct"),
                fatFreeMassKg: row.double("fat_free_mass_kg"),
                ffmi: row.double("ffmi"),
                normalizedFfmi: row.double("normalized_ffmi"),
                bmr: row.double("bmr")
            )
            context.insert(m)
            dupSet.insert(key)
            imported += 1
        }
        return (imported, skipped, errors)
    }

    private static func measurementKey(date: Date, weightKg: Double) -> String {
        let seconds = Int(date.timeIntervalSince1970)
        let cents = Int((weightKg * 100).rounded())
        return "\(seconds)|\(cents)"
    }

    // MARK: - Pass 1: Water log

    private static func importWaterLog(csv: Data, context: ModelContext) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        let existing = try context.fetch(FetchDescriptor<WaterEntry>())
        var dupSet = Set<String>()
        for e in existing {
            dupSet.insert("\(Int(e.date.timeIntervalSince1970))|\(e.amountMl)")
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            // row.int("amount_ml") parste jede Zahl, auch 0
            // oder negativ — analog zum bereits gefixten quantity>0-Guard in
            // importMealItems. Ohne denselben Guard hier konnte ein Import
            // eine negative Trinkmenge uebernehmen, die die Tagessumme in
            // WaterTrackerView/DashboardView stillschweigend verfaelscht.
            guard let date = row.date("date_utc"),
                  let ml = row.int("amount_ml"), ml > 0 else {
                errors.append(.init(line: row.lineNumber, reason: "missing date_utc or invalid amount_ml"))
                continue
            }
            let key = "\(Int(date.timeIntervalSince1970))|\(ml)"
            if dupSet.contains(key) {
                skipped += 1
                continue
            }
            let e = WaterEntry(date: date, amountMl: ml)
            context.insert(e)
            dupSet.insert(key)
            imported += 1
        }
        return (imported, skipped, errors)
    }

    /// `CSVRow.bool(_:)` liest eine leere ODER ganz fehlende Spalte als
    /// `false` (etabliertes Verhalten für bestehende Felder, deren Default
    /// historisch "false" ist). Für ein Feld, dessen Legacy-Default NICHT
    /// `false` sein soll (z.B. `is_active`/`is_custom`/
    /// `smart_progression_enabled` — ein `??`-Fallback nach `row.bool(key)`
    /// greift dort nie, weil `bool()` schon vorher `false` liefert statt
    /// `nil`), braucht es diesen strikt dreiwertigen Parser: leer/fehlend
    /// → `nil`, sonst wie `CSVRow.bool`. Ursprünglich nur für P6.3s
    /// überspringbare Ja/Nein-Fragen gedacht, jetzt generischer Helfer für
    /// jeden Bool mit Legacy-Default ≠ `false`.
    ///
    /// Not `private`: `@testable`-only Sichtbarkeit, damit
    /// `DataImportLegacyColumnDefaultTests` die Unterscheidung
    /// fehlende-Spalte-vs-explizit-false direkt prüfen kann, ohne dafür
    /// einen kompletten ZIP-Roundtrip aufzubauen.
    static func optionalSkippableBool(_ row: CSVRow, _ key: String) -> Bool? {
        guard let raw = row.optionalString(key) else { return nil }
        switch raw.lowercased() {
        case "true", "1": return true
        case "false", "0": return false
        default: return nil
        }
    }

    /// `periodic_checkins.csv` — jede Antwortspalte ist nil-sicher
    /// (fehlende/alte Spalte oder übersprungene Frage lesen als `nil`, nie
    /// als ein "negativer" Default). Dedup-Key über Datum + alle Antworten,
    /// nicht nur Datum, damit zwei inhaltlich unterschiedliche Rückblicke
    /// am selben Tag (z.B. Backup-Merge zweier Geräte) beide erhalten bleiben.
    private static func importPeriodicCheckIns(csv: Data, context: ModelContext) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        let existing = try context.fetch(FetchDescriptor<PeriodicCheckIn>())
        func key(for c: PeriodicCheckIn) -> String {
            // complaintsNote ist Freitext: "-" als Nil-Sentinel kollidiert mit einer
            // woertlichen Nutzereingabe "-", ein enthaltenes "|" wuerde zudem die
            // nachfolgenden Feldgrenzen verschieben - deshalb delimiter-frei kodiert.
            let noteKey = c.complaintsNote.map { "N" + Data($0.utf8).base64EncodedString() } ?? "X"
            return "\(Int(c.date.timeIntervalSince1970))|\(c.frequencyFeedbackRaw.map(String.init) ?? "-")|"
                + "\(c.durationFeedbackRaw.map(String.init) ?? "-")|\(c.hadComplaints.map(String.init) ?? "-")|"
                + "\(noteKey)|\(c.goalStillCurrent.map(String.init) ?? "-")|"
                + "\(c.exertionFeedbackRaw.map(String.init) ?? "-")"
        }
        var dupSet = Set(existing.map(key(for:)))

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            guard let date = row.date("date_utc") else {
                errors.append(.init(line: row.lineNumber, reason: "missing date_utc"))
                continue
            }
            let checkIn = PeriodicCheckIn(
                date: date,
                frequencyFeedback: row.int("frequency_feedback").flatMap(FrequencyFeedback.init(rawValue:)),
                durationFeedback: row.int("duration_feedback").flatMap(DurationFeedback.init(rawValue:)),
                hadComplaints: optionalSkippableBool(row, "had_complaints"),
                complaintsNote: row.optionalString("complaints_note"),
                goalStillCurrent: optionalSkippableBool(row, "goal_still_current"),
                exertionFeedback: row.int("exertion_feedback").flatMap(ExertionFeedback.init(rawValue:))
            )
            let rowKey = key(for: checkIn)
            if dupSet.contains(rowKey) {
                skipped += 1
                continue
            }
            context.insert(checkIn)
            dupSet.insert(rowKey)
            imported += 1
        }
        return (imported, skipped, errors)
    }

    // MARK: - Pass 1: Meals

    /// `meals.csv` — Dedup-Key wie bei `workouts.csv`: Sekunden-Granularitaet
    /// auf `date` (kein User legt zwei Mahlzeiten in derselben Sekunde an),
    /// plus `meal_type`, da `MealEntry` mehrere Eintraege desselben Typs am
    /// selben Tag ausdruecklich erlaubt (siehe `MealEntry`-Doku) — nur der
    /// exakt gleiche Zeitstempel UND Typ gilt als derselbe Export-Zeile.
    /// Registriert jede Zeile (neu ODER Duplikat) in `idMap`, damit
    /// `meal_items.csv` (Pass 2) den `meal_id`-FK aufloesen kann.
    private static func importMeals(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        let existing = try context.fetch(FetchDescriptor<MealEntry>())
        func key(_ date: Date, _ mealType: String) -> String {
            "\(Int(date.timeIntervalSince1970))|\(mealType)"
        }
        var dupIndex: [String: MealEntry] = [:]
        for m in existing {
            dupIndex[key(m.date, m.mealTypeRaw)] = m
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            let exportID = row["id"]
            guard let date = row.date("date_utc") else {
                errors.append(.init(line: row.lineNumber, reason: "missing date_utc"))
                continue
            }
            let mealType = MealType(rawValue: row["meal_type"]) ?? .snack
            let rowKey = key(date, mealType.rawValue)
            if let dup = dupIndex[rowKey] {
                if !exportID.isEmpty { idMap[exportID] = dup }
                skipped += 1
                continue
            }
            let meal = MealEntry(date: date, mealType: mealType)
            context.insert(meal)
            dupIndex[rowKey] = meal
            if !exportID.isEmpty { idMap[exportID] = meal }
            imported += 1
        }
        return (imported, skipped, errors)
    }

    // MARK: - Pass 1: Custom Food Catalog

    /// Online-importierte/manuell angelegte Katalogeintraege — niemals
    /// `.seeded` (die kommen aus `FoodCatalogSeeder`, nicht aus einem
    /// Backup). Dedup ueber `catalog_id`, die stabile UUID aus
    /// `FoodCatalogEntry.init(displayName:source:...)`: anders als z.B.
    /// Gear/Messungen gibt es hier keinen fachlichen Dedup-Schluessel
    /// (zwei Nutzer-Eintraege koennen denselben Namen+Naehrwerte haben,
    /// z.B. zwei unabhaengig erfasste "Linsensuppe"-Rezepte) — die
    /// catalog_id selbst ist der einzig verlaessliche Schluessel, exakt wie
    /// `template_id` bei `importCustomExercises`.
    private static func importCustomFoodCatalog(
        csv: Data,
        context: ModelContext
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        let existing = try context.fetch(FetchDescriptor<FoodCatalogEntry>())
        var existingIDs = Set(existing.map(\.catalogID))
        // Ein Strichcode gehoert zu einem Eintrag: der vorhandene behaelt ihn, sonst waere ein Scan mehrdeutig.
        var takenCodes = Set(existing.compactMap(\.productCode))

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            let catalogID = row.optionalString("catalog_id") ?? ""
            let displayName = row.optionalString("display_name") ?? ""
            guard !catalogID.isEmpty,
                  !displayName.isEmpty,
                  let source = FoodCatalogEntrySource(rawValue: row["source"]), source != .seeded,
                  let category = FoodCategory(rawValue: row["category"]) else {
                errors.append(.init(line: row.lineNumber, reason: "missing or invalid catalog_id/display_name/source/category"))
                continue
            }
            // OFF-01: Fehlende Werte sind zulaessig (unbekannt), solange
            // mindestens ein Makro bekannt ist — exakt das, was `FoodCatalogEntry`
            // aus Open Food Facts speichern kann. Ein Eintrag ganz OHNE Werte
            // liefert keine Information und wird weiterhin verworfen.
            let mask = Self.knownNutrientMask(row["known_nutrients"])
            let kcal = NutrientsImport.value(row, key: "kcal_per_100g", bit: 1, mask: mask).value
            let protein = NutrientsImport.value(row, key: "protein_per_100g", bit: 2, mask: mask).value
            let carbs = NutrientsImport.value(row, key: "carbs_per_100g", bit: 4, mask: mask).value
            let fat = NutrientsImport.value(row, key: "fat_per_100g", bit: 8, mask: mask).value
            guard mask != 0 else {
                errors.append(.init(line: row.lineNumber, reason: "no known nutrient values"))
                continue
            }
            if existingIDs.contains(catalogID) {
                skipped += 1
                continue
            }
            let entry = FoodCatalogEntry(
                displayName: displayName,
                source: source,
                category: category,
                kcalPer100g: kcal,
                proteinPer100g: protein,
                carbsPer100g: carbs,
                fatPer100g: fat,
                pieceWeightGrams: row.double("piece_weight_grams"),
                densityGramsPerMl: row.double("density_grams_per_ml")
            )
            // `entry.knownNutrientMaskRaw` NICHT nachtraeglich mit dem rohen
            // `mask` ueberschreiben: der Init oben hat sie bereits korrekt aus
            // kcal/protein/carbs/fat (nil = unknown) berechnet - das erfasst
            // zusaetzlich zur Spalten-Maske auch eine Demotion durch einen
            // ungueltigen/negativen Rohwert (siehe NutrientsImport.value).
            // Stabile ID aus dem Backup wiederherstellen (der Init oben
            // generiert per Default eine frische) — sonst loest
            // `meal_items.catalog_id` nach einem Restore ins Leere.
            entry.catalogID = catalogID
            if let code = row.optionalString("product_code"), takenCodes.insert(code).inserted {
                entry.productCode = code
            }
            context.insert(entry)
            existingIDs.insert(catalogID)
            imported += 1
        }
        return (imported, skipped, errors)
    }

    // MARK: - Essenspläne (Plan in Pass 1, Zuweisungen in Pass 2)

    private static func importDailyMealPlans(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        // Verglichen wird der Kalendertag: Ein Plan desselben Tages kann in einer
        // anderen Zeitzone angelegt worden sein.
        var occupied: Set<Int> = []
        var emptyByDay: [Int: DailyMealPlan] = [:]
        for plan in try context.fetch(FetchDescriptor<DailyMealPlan>()) {
            let day = PlanDay.key(plan.date)
            if plan.assignments.isEmpty { emptyByDay[day] = plan } else { occupied.insert(day) }
        }

        let result = MealPlanCSV.planRows(reader, occupied: occupied)
        var written: [Date: DailyMealPlan] = [:]
        for row in result.rows {
            // Ein leerer Plan desselben Tages wird gefuellt, damit je Tag einer bleibt.
            let plan: DailyMealPlan
            if let existing = written[row.date] {
                plan = existing
            } else if let empty = emptyByDay.removeValue(forKey: PlanDay.key(row.date)) {
                plan = empty
                written[row.date] = empty
            } else {
                plan = DailyMealPlan(date: row.date)
                context.insert(plan)
                written[row.date] = plan
            }
            // Der Init rundet auf den Tagesbeginn der jetzigen Zeitzone - gesetzt wird danach.
            plan.date = row.date
            plan.generatorWarning = row.generatorWarning
            plan.isManuallyAdjusted = row.isManuallyAdjusted
            if !row.exportID.isEmpty { idMap[row.exportID] = plan }
        }
        let errors = result.issues.map { RowError(line: $0.line, reason: $0.reason) }
        return (result.rows.count, result.skipped, errors)
    }

    private static func importPlannedMealAssignments(
        csv: Data,
        context: ModelContext,
        idMap: [String: AnyObject]
    ) -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        let result = MealPlanCSV.mealRows(reader)
        var imported = 0
        var skipped = 0
        for row in result.rows {
            // Ohne Plan: der Tag war schon belegt, oder die Zuweisung ist verwaist.
            guard let plan = idMap[row.planExportID] as? DailyMealPlan else {
                skipped += 1
                continue
            }
            let assignment = PlannedMealAssignment(
                recipeID: row.recipeID,
                mealType: row.mealType,
                portionMultiplier: row.portionMultiplier
            )
            context.insert(assignment)
            assignment.plan = plan
            imported += 1
        }
        let errors = result.issues.map { RowError(line: $0.line, reason: $0.reason) }
        return (imported, skipped, errors)
    }

    // MARK: - Pass 2: Plan Days

    private static func importPlanDays(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        var errors: [RowError] = []
        var imported = 0

        for row in reader.rows() {
            let exportID = row["id"]
            let planID = row["plan_id"]
            // Orphan-Toleranz. TrainingDay.plan ist optional, also
            // erlauben wir Days mit nil plan (z.B. exportierter Bestand,
            // dessen ursprünglicher Plan via .nullify-deleteRule entfernt
            // wurde). Wenn planID leer ist → kein Lookup, day kommt rein
            // ohne Plan-Backref. Wenn planID gesetzt aber unknown → wir
            // loggen einen Hinweis, importieren aber trotzdem (besser ein
            // orphan-Day mit Snapshot als verlorene Plan-Struktur).
            let plan = idMap[planID] as? TrainingPlan
            if !planID.isEmpty && plan == nil {
                errors.append(.init(line: row.lineNumber, reason: "plan_id \(planID) not found — importing as orphan"))
            }
            let name = row.optionalString("name") ?? ""
            guard !name.isEmpty else {
                errors.append(.init(line: row.lineNumber, reason: "missing name"))
                continue
            }
            let type = DayType(rawValue: row["type"]) ?? .custom
            let intensity = DayIntensity(rawValue: row["next_intensity"]) ?? .normal
            // Additive Spalten, siehe DataExportService.buildDays.
            // Aeltere ZIPs ohne sie -> beide nil, exakt der schon immer
            // bestehende "normaler Satz/Wiederholungs-Tag"-Bestandsfall.
            let timeFormat = row.optionalString("time_format").flatMap(WorkoutTimeFormat.init(rawValue:))
            // Nutzer-Feedback (13. August, zweite Runde): additive Spalten,
            // siehe DataExportService.buildDays - aeltere ZIPs ohne sie ->
            // alle drei nil, der Bestandsfall "kein Zirkel-Tag".
            let circuitMode = row.optionalString("circuit_mode").flatMap(CircuitRoundMode.init(rawValue:))
            // Paket 2 (Komponente 4): additive Spalten, siehe
            // DataExportService.buildDays - aeltere ZIPs ohne sie -> alle
            // sechs nil, der Bestandsfall "kein Ausdauer-Intervall-Tag".
            let enduranceWarmupDurationSeconds = row.int("endurance_warmup_seconds")
            let enduranceCooldownDurationSeconds = row.int("endurance_cooldown_seconds")
            let enduranceIntervalRounds = row.int("endurance_interval_rounds")
            let enduranceWorkDurationSeconds = row.int("endurance_work_duration_seconds")
            let enduranceWorkDistanceKm = row.double("endurance_work_distance_km")
            let enduranceRestDurationSeconds = row.int("endurance_rest_duration_seconds")
            // `generation_fingerprint`/`generator_sequence_index`
            // fehlten hier komplett, siehe DataExportService.buildDays. Aeltere
            // ZIPs ohne die Spalten -> beide nil, exakt der Bestandsfall
            // "kein Wizard-Tag" (siehe Feld-Dokumentation auf TrainingDay).
            let generationFingerprint = row.optionalString("generation_fingerprint")
            let generatorSequenceIndex = row.int("generator_sequence_index")
            // Paket 2 (Sportart-Unterscheidung): additive Spalte, siehe
            // DataExportService.buildDays - aeltere ZIPs ohne sie -> nil,
            // der Bestandsfall "nicht festgelegt".
            let enduranceSportKind = row.optionalString("endurance_sport_kind").flatMap(TrainingTypeKind.init(rawValue:))
            // Phase B (Laufcoaching Dual-Path, Task 5): additive Spalte,
            // siehe DataExportService.buildDays - aeltere ZIPs ohne sie ->
            // `false`, derselbe "kein Beweis" Bestandsfall wie bei jedem
            // vor dieser Ergaenzung instanziierten Alt-Plan.
            let isAutoFilledPlaceholder = row.bool("is_auto_filled_placeholder") ?? false

            let day = TrainingDay(
                name: name,
                customName: row.optionalString("custom_name"),
                weekday: row.int("weekday").flatMap { (1...7).contains($0) ? $0 : nil } ?? 1,
                type: type,
                nextIntensity: intensity,
                plan: plan,
                localizationKey: row.optionalString("localization_key"),
                timeFormat: timeFormat,
                timeCapMinutes: row.int("time_cap_minutes"),
                circuitRounds: row.int("circuit_rounds"),
                circuitRestSeconds: row.int("circuit_rest_seconds"),
                circuitMode: circuitMode,
                enduranceWarmupDurationSeconds: enduranceWarmupDurationSeconds,
                enduranceCooldownDurationSeconds: enduranceCooldownDurationSeconds,
                enduranceIntervalRounds: enduranceIntervalRounds,
                enduranceWorkDurationSeconds: enduranceWorkDurationSeconds,
                enduranceWorkDistanceKm: enduranceWorkDistanceKm,
                enduranceRestDurationSeconds: enduranceRestDurationSeconds,
                enduranceSportKind: enduranceSportKind,
                generationFingerprint: generationFingerprint,
                generatorSequenceIndex: generatorSequenceIndex,
                isAutoFilledPlaceholder: isAutoFilledPlaceholder
            )
            context.insert(day)
            if !exportID.isEmpty { idMap[exportID] = day }
            imported += 1
        }
        return (imported, 0, errors)
    }

    // MARK: - Pass 2: Workouts

    private static func importWorkouts(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        // Dedup-Index: startTime → existierende Session. Sub-Sekunde
        // genügt (kein User wird zwei Workouts in der gleichen Sekunde
        // starten).
        let existing = try context.fetch(FetchDescriptor<WorkoutSession>())
        var dupIndex: [Int: WorkoutSession] = [:]
        for s in existing {
            dupIndex[Int(s.startTime.timeIntervalSince1970)] = s
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            let exportID = row["id"]
            guard let start = row.date("start_time_utc"),
                  let end = row.date("end_time_utc") else {
                errors.append(.init(line: row.lineNumber, reason: "missing start_time_utc or end_time_utc"))
                continue
            }
            let key = Int(start.timeIntervalSince1970)
            if let existingSession = dupIndex[key] {
                // Duplikat — den existierenden in die idMap eintragen,
                // damit nachfolgende workout_sets diesen Session-Pointer
                // benutzen statt neue Logs an einen neuen leeren Container
                // zu hängen.
                if !exportID.isEmpty { idMap[exportID] = existingSession }
                skipped += 1
                continue
            }
            // Additive Spalten, siehe DataExportService.
            // buildWorkouts. Aeltere ZIPs ohne sie -> `timeFormatSnapshot`
            // bleibt nil (normale Krafteinheit), die restlichen Felder ihre
            // Modell-Defaults (nil/false) - unveraendertes Verhalten von vorher.
            let timeFormatSnapshot = row.optionalString("time_format_snapshot").flatMap(WorkoutTimeFormat.init(rawValue:))
            // Paket 2 (Komponente 4): additive Spalten, siehe
            // DataExportService.buildWorkouts - aeltere ZIPs ohne sie ->
            // alle sieben Modell-Defaults (nil/false), der Bestandsfall
            // "keine Ausdauer-Intervall-Session".
            let endurancePhase = row.optionalString("endurance_phase").flatMap(EnduranceIntervalPhase.init(rawValue:))

            let durationMinutes = row.int("duration_minutes") ?? 0
            let exerciseCount = row.int("exercise_count") ?? 0
            let totalSets = row.int("total_sets") ?? 0
            let totalVolumeKg = row.double("total_volume_kg") ?? 0
            guard durationMinutes >= 0, exerciseCount >= 0, totalSets >= 0, totalVolumeKg >= 0 else {
                errors.append(.init(line: row.lineNumber, reason: "negative duration_minutes/exercise_count/total_sets/total_volume_kg"))
                continue
            }

            let s = WorkoutSession(
                startTime: start,
                endTime: end,
                durationMinutes: durationMinutes,
                exerciseCount: exerciseCount,
                totalSets: totalSets,
                totalVolumeKg: totalVolumeKg,
                notes: row.optionalString("notes"),
                isCompleted: row.bool("is_completed") ?? true,
                isRestDay: row.bool("is_rest_day") ?? false,
                isAdHoc: row.bool("is_ad_hoc") ?? false,
                dayName: row.optionalString("day_name_snapshot"),
                timeFormatSnapshot: timeFormatSnapshot,
                roundsCompleted: row.int("rounds_completed"),
                partialReps: row.int("partial_reps"),
                partialRepsExerciseName: row.optionalString("partial_reps_exercise_name"),
                partialRepsExerciseIndex: row.int("partial_reps_exercise_index"),
                finishTimeSeconds: row.int("finish_time_seconds"),
                forTimeCheckedRoundsRaw: row.optionalString("for_time_checked_rounds_raw"),
                completedMinuteCount: row.int("completed_minute_count"),
                circuitRoundsCompleted: row.int("circuit_rounds_completed"),
                circuitRestEndDate: row.date("circuit_rest_end_date_utc"),
                circuitCurrentRoundCheckedRaw: row.optionalString("circuit_current_round_checked_raw"),
                completedTarget: row.bool("completed_target") ?? false,
                endurancePhase: endurancePhase,
                enduranceCurrentRoundNumber: row.int("endurance_current_round_number"),
                enduranceRoundsCompleted: row.int("endurance_rounds_completed"),
                endurancePhaseEndDate: row.date("endurance_phase_end_date_utc"),
                endurancePausedRemainingSeconds: row.int("endurance_paused_remaining_seconds"),
                enduranceWarmupSkipped: row.bool("endurance_warmup_skipped") ?? false,
                enduranceCooldownSkipped: row.bool("endurance_cooldown_skipped") ?? false,
                importSourceName: row.optionalString("import_source_name"),
                healthKitSampleUUID: row.optionalString("healthkit_sample_uuid")
            )
            if let feeling = row.int("session_feeling"), SessionFeeling(rawValue: feeling) != nil {
                s.sessionFeeling = feeling
            }
            // P8 Stufe-2: Snapshot-Payload 1:1 uebernehmen, NICHT ueber
            // `TrainingDayContentSnapshotWriter.capture` neu erzeugen — das
            // wuerde den damaligen Stand durch den HEUTIGEN Stand des (per
            // idMap gleich unten verknuepften) Tages ersetzen, also genau
            // den nachtraeglich erfundenen historischen Startzustand
            // erzeugen, den dieses Feature verhindern soll. Eine
            // beschaedigte oder zukuenftig-versionierte Payload wird hier
            // bewusst NICHT geprueft/repariert — das entscheidet erst der
            // Lesezugriff (`contentSnapshotState`), nie der Import.
            // Fehlende Spalte (Altbackup) -> `optionalString`/`date` liefern
            // nil -> "nie erfasst", niemals rueckwirkend aufgefuellt.
            s.contentSnapshotJSON = row.optionalString("content_snapshot_json")
            s.contentSnapshotCapturedAt = row.date("content_snapshot_captured_at_utc")
            if let gear = idMap[row["gear_id"]] as? Gear { s.gear = gear }
            let dayID = row["day_id"]
            let day = idMap[dayID] as? TrainingDay
            if !dayID.isEmpty && day == nil {
                errors.append(.init(line: row.lineNumber, reason: "day_id \(dayID) not found — importing as orphan"))
            }
            s.day = day

            context.insert(s)
            dupIndex[key] = s
            if !exportID.isEmpty { idMap[exportID] = s }
            imported += 1
        }
        return (imported, skipped, errors)
    }

    // MARK: - Pass 3: Exercises

    private static func importPlanExercises(
        csv: Data,
        context: ModelContext,
        idMap: inout [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        var errors: [RowError] = []
        var imported = 0
        var pendingSwapRefs: [(exercise: Exercise, originalExportID: String)] = []

        for row in reader.rows() {
            let exportID = row["id"]
            let dayID = row["day_id"]
            // Orphan-Toleranz analog zu PlanDays. Exercise.day ist
            // Optional — wir importieren auch wenn day nicht in idMap, mit
            // einer Info-Zeile in den errors.csv (nicht abbrechend).
            let day = idMap[dayID] as? TrainingDay
            if !dayID.isEmpty && day == nil {
                errors.append(.init(line: row.lineNumber, reason: "day_id \(dayID) not found — importing as orphan"))
            }
            let name = ExerciseLegacyNames.canonicalName(for: row.optionalString("name") ?? "")
            guard !name.isEmpty else {
                errors.append(.init(line: row.lineNumber, reason: "missing name"))
                continue
            }
            let role = ExerciseRole(rawValue: row["role"]) ?? .workingSet
            let recovery = ExerciseRecoveryClass(rawValue: row["recovery_class"]) ?? .medium
            let supersetId = UUID(uuidString: row["superset_id"])
            let primaryMuscle = MuscleGroup(rawValue: row["primary_muscle"])
            let equipment = Equipment(rawValue: row["equipment"])
            // "exercise_template_id"
            // traegt die STABILE Vorlagen-ID (siehe importCustomExercises),
            // aufgeloest ueber idMap auf die tatsaechlich in DIESEM Import
            // verwendete Vorlage (neu angelegt ODER per Dedup wiederverwendet
            // — beide Faelle sind in idMap hinterlegt). Fehlt custom_exercises.csv
            // im ZIP (sollte nicht vorkommen) oder ist die Spalte leer
            // (Backup von vor dieser Phase), bleibt es defensiv beim rohen
            // UUID-Parse bzw. `nil` — nie geraten.
            let exerciseTemplateID: UUID? = row.optionalString("exercise_template_id").flatMap { raw in
                (idMap[raw] as? ExerciseTemplate)?.id ?? UUID(uuidString: raw)
            }

            // Alle vier Felder parsen jede Zahl, auch
            // negative — ein negatives `sets` liess ExerciseCard beim
            // Oeffnen abstuerzen (`0..<content.sets` verletzt Swifts
            // Range-Vorbedingung), analog zum bestehenden Guard in importPRs.
            let sets = row.int("sets") ?? 3
            let repsMin = row.int("reps_min") ?? 8
            let repsMax = row.int("reps_max") ?? 12
            let restSeconds = row.int("rest_seconds") ?? 90
            // Auch nach oben begrenzt: die Trainingsansicht legt je Satz eine Zeile an.
            guard (0...100).contains(sets), (0...10_000).contains(repsMin), (0...10_000).contains(repsMax),
                  (0...86_400).contains(restSeconds) else {
                errors.append(.init(line: row.lineNumber, reason: "sets/reps_min/reps_max/rest_seconds out of range"))
                continue
            }

            let e = Exercise(
                name: name,
                exerciseTemplateID: exerciseTemplateID,
                customName: row.optionalString("custom_name"),
                sets: sets,
                repsMin: repsMin,
                repsMax: repsMax,
                restSeconds: restSeconds,
                notes: row.optionalString("notes"),
                suggestedWeight: row.double("suggested_weight_kg"),
                orderIndex: row.int("order_index") ?? 0,
                targetRir: row.double("target_rir").map(Float.init) ?? 2.0,
                weightReducedNote: row.optionalString("weight_reduced_note"),
                isCardio: row.bool("is_cardio") ?? false,
                isTimeBased: row.bool("is_time_based") ?? false,
                isArchived: row.bool("is_archived") ?? false,
                smartProgressionEnabled: optionalSkippableBool(row, "smart_progression_enabled") ?? true,
                progressionStep: row.double("progression_step") ?? 2.5,
                isCompound: row.bool("is_compound") ?? false,
                targetDistanceKm: row.double("target_distance_km"),
                targetDurationMinutes: row.int("target_duration_minutes"),
                supersetId: supersetId,
                role: role,
                systemicFatigueFactor: row.double("systemic_fatigue_factor") ?? 0.35,
                localMuscleDamageFactor: row.double("local_muscle_damage_factor") ?? 0.35,
                cnsDemandFactor: row.double("cns_demand_factor") ?? 0.25,
                axialLoadFactor: row.double("axial_load_factor") ?? 0.20,
                technicalComplexityFactor: row.double("technical_complexity_factor") ?? 0.30,
                recoveryClass: recovery,
                primaryMuscle: primaryMuscle,
                equipment: equipment,
                day: day
            )
            if let cardioEquipRaw = row.optionalString("cardio_equipment") {
                e.cardioEquipmentRaw = cardioEquipRaw
            }
            // Paket 2 (Sportart-Unterscheidung): additive Spalte, aeltere
            // ZIPs ohne sie -> bleibt nil, der Bestandsfall "nicht
            // festgelegt".
            if let sportKindRaw = row.optionalString("endurance_sport_kind") {
                e.enduranceSportKindRaw = sportKindRaw
            }
            // Phase 5: additive Spalten, aeltere ZIPs ohne sie -> nil.
            e.targetPaceMinutesPerKm = row.double("target_pace_minutes_per_km")
            e.coachingRationale = row.optionalString("coaching_rationale")
            // Deload-Zustand normalisieren. Wurde das Backup mitten
            // in einer Deload-Woche erstellt, enthält
            // suggested_weight_kg das HALBIERTE Gewicht und
            // deload_original_weight das Original. Der Deload-Timer lebt in
            // AppStorage und ist nicht portabel — ohne Normalisierung
            // blieben die reduzierten Gewichte auf dem neuen Gerät dauerhaft
            // hängen (kein Banner, kein Auto-Restore). Deshalb: Original
            // zurückschreiben, Snapshot leer lassen — der Import landet im
            // sauberen Nicht-Deload-Zustand.
            e.deloadRestoredAt = row.date("deload_restored_at_utc")
            // Fehlende Spalte (Altbackup) = nicht vom Ortswechsel ausgeblendet.
            e.archivedByEnvironmentChange = row.bool("archived_by_environment_change") ?? false
            if let original = row.double("deload_original_weight"), original > 0 {
                e.suggestedWeight = original
                // Das ist ein Deload-Ende: die Saetze aus dem Backup duerfen nicht vorbelegen (`SetWeightPrefill`).
                e.deloadRestoredAt = Date()
            }
            context.insert(e)
            if !exportID.isEmpty { idMap[exportID] = e }
            // Swap-Referenz erst nach dem Durchlauf aufloesen — die
            // Original-Uebung kann in derselben Datei WEITER UNTEN stehen und
            // waere hier noch nicht in der idMap.
            if let originalID = row.optionalString("swapped_from_original") {
                pendingSwapRefs.append((exercise: e, originalExportID: originalID))
            }
            imported += 1
        }

        // Zweiter Durchlauf fuer die Swap-Referenzen (DEL-091
        // Urlaubs-Modus). Ohne diese Spalte war das Original nach einem Restore
        // verloren und der Tausch nicht mehr zuruecknehmbar. Nicht aufloesbare
        // Referenzen sind kein Fehler, sondern erwartbar bei Teil-Backups —
        // sie landen als Info in errors.csv.
        for ref in pendingSwapRefs {
            if let original = idMap[ref.originalExportID] as? Exercise {
                ref.exercise.swappedFromOriginal = original
            } else {
                errors.append(.init(
                    line: 0,
                    reason: "swapped_from_original \(ref.originalExportID) not found — Swap-Referenz bleibt leer"
                ))
            }
        }
        return (imported, 0, errors)
    }

    // MARK: - Pass 3: Logs

    private static func importLogs(
        csv: Data,
        context: ModelContext,
        idMap: [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        // Dedup-Strategie für Logs: session.startTime + logDate + setIndex +
        // nameSnapshot (DEL-225: logDate ist neu, siehe `logKey`).
        // Wir bauen den Index aus den BESTEHENDEN Logs (vor diesem Import-Lauf).
        // Die in diesem Lauf neu eingefügten Sessions haben per Definition
        // keine bestehenden Logs, also können wir nicht-naiv ohne Konflikt
        // einfügen.
        let existing = try context.fetch(FetchDescriptor<ExerciseLog>())
        var dupSet = Set<String>()
        for l in existing {
            dupSet.insert(Self.logKey(
                // `?? l.date` ist entscheidend und war der Grund,
                // warum Orphan-Logs bei JEDEM Import erneut eingefuegt wurden.
                // Die Lese-Seite unten setzt bei fehlender Session den
                // Log-eigenen `date` als Session-Anker ein (`?? date`), diese
                // Seite liess das Feld dagegen leer und der Schluessel begann
                // mit "-1". Fuer Logs ohne Session-Backref (DEL-189-Pfad)
                // konnten die beiden Schluessel deshalb nie uebereinstimmen —
                // ein Re-Import derselben ZIP legte den Orphan jedes Mal neu an.
                sessionStart: l.session?.startTime ?? l.date,
                logDate: l.date,
                setIndex: l.setIndex,
                nameSnapshot: l.exerciseNameSnapshot
            ))
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            let sessionID = row["session_id"]
            // ExerciseLog.session ist optional (DEL-051 Snapshot-
            // Pattern: PR-Detection liest exerciseNameSnapshot, nicht den
            // session-Pointer). Orphan-Logs werden importiert, damit die
            // History (32KB workout_sets!) zurückkommt, auch wenn der
            // session-Backref leer ist.
            let session = idMap[sessionID] as? WorkoutSession
            if !sessionID.isEmpty && session == nil {
                errors.append(.init(line: row.lineNumber, reason: "session_id \(sessionID) not found — importing as orphan"))
            }
            guard let date = row.date("date_utc") else {
                errors.append(.init(line: row.lineNumber, reason: "missing date_utc"))
                continue
            }
            let setIndex = row.int("set_index") ?? 0
            let nameSnap = row.optionalString("exercise_name_snapshot").map(ExerciseLegacyNames.canonicalName(for:))
            let dupKey = Self.logKey(
                // Dedup über session.startTime falls vorhanden, sonst über
                // den Log-eigenen `date` — orphan-Logs haben keinen Session-
                // Pointer mehr.
                sessionStart: session?.startTime ?? date,
                logDate: date,
                setIndex: setIndex,
                nameSnapshot: nameSnap
            )
            if dupSet.contains(dupKey) {
                skipped += 1
                continue
            }

            let exercise = idMap[row["exercise_id"]] as? Exercise

            // Alle Zahlenfelder parsten jede Zahl, auch
            // negative — ein Satz kann nie negatives Gewicht/Wdh./RPE/RIR/
            // Distanz/Dauer haben. Ohne diesen Guard landete ein korrupter
            // Wert unveraendert in SetRow.previousLogHint (zeigt weight/reps
            // direkt an, z.B. "-80.0 kg × -5"), analog zum importPRs-Fix oben.
            let weight = row.double("weight_kg") ?? 0
            let reps = row.int("reps") ?? 0
            let rpe = row.double("rpe") ?? 0
            let rir = row.double("rir").map(Float.init) ?? 0
            let distanceKm = row.double("distance_km")
            let durationSeconds = row.int("duration_seconds")
            guard weight >= 0, reps >= 0, rpe >= 0, rir >= 0,
                  (distanceKm ?? 0) >= 0, (durationSeconds ?? 0) >= 0 else {
                errors.append(.init(line: row.lineNumber, reason: "negative weight_kg/reps/rpe/rir/distance_km/duration_seconds"))
                continue
            }

            let log = ExerciseLog(
                date: date,
                setIndex: setIndex,
                weight: weight,
                reps: reps,
                rpe: rpe,
                rir: rir,
                comment: row.optionalString("comment"),
                exercise: exercise,
                session: session,
                distanceKm: distanceKm,
                durationSeconds: durationSeconds
            )
            // Snapshot-Felder explizit überschreiben — der Init zieht sie aus
            // der Live-Exercise, aber wir importieren die HISTORISCHE Wahrheit
            // (manuell gepflegte oder migrierte Snapshots dürfen nicht
            // verlorengehen).
            log.exerciseNameSnapshot = nameSnap
            // Wie bei exercise_template_id
            // auf Exercise (importPlanExercises) — ueber idMap auf die in
            // DIESEM Import tatsaechlich verwendete Vorlage aufloesen.
            log.exerciseTemplateIDSnapshot = row.optionalString("exercise_template_id_snapshot").flatMap { raw in
                (idMap[raw] as? ExerciseTemplate)?.id ?? UUID(uuidString: raw)
            }
            log.exerciseIsCardioSnapshot = row.bool("exercise_is_cardio_snapshot") ?? false
            log.exerciseIsTimeBasedSnapshot = row.bool("exercise_is_time_based_snapshot") ?? false
            log.exerciseCardioEquipmentSnapshot = row.optionalString("exercise_cardio_equipment_snapshot")
            log.exerciseEnduranceSportKindSnapshot = row.optionalString("exercise_endurance_sport_kind_snapshot")
            log.exerciseRoleSnapshot = row.optionalString("exercise_role_snapshot")
            log.exerciseOrderIndexSnapshot = row.int("exercise_order_index_snapshot")

            context.insert(log)
            dupSet.insert(dupKey)
            imported += 1
        }
        return (imported, skipped, errors)
    }

    /// Dedup-Schluessel eines Satzes.
    ///
    /// `logDate` ist neu und behebt einen stillen Datenverlust. Vorher
    /// bestand der Schluessel aus (session.startTime, setIndex, nameSnapshot).
    /// Wer dieselbe Uebung ZWEIMAL in einem Training hatte — schwerer
    /// Hauptsatz frueh, Back-off-Saetze spaeter, ein voellig normales Muster,
    /// und nichts in der App verhindert es — bekam fuer beide Serien
    /// (gleiche Session, gleicher Name, Satz-Index jeweils ab 0) identische
    /// Schluessel. Die komplette zweite Serie wurde beim Import als Duplikat
    /// verworfen.
    ///
    /// Warum der Log-Zeitstempel und nicht die Uebungs-Identitaet: Die
    /// Uebungs-Identitaet waere die intuitive Wahl, macht den Import aber
    /// KAPUTT. `importPlanExercises` hat kein Dedup, ein zweiter Import
    /// derselben ZIP legt also neue Exercise-Rows an. Ein Schluessel ueber
    /// deren Identitaet wuerde dann nicht mehr matchen und saemtliche Logs
    /// erneut einfuegen — aus "verliert Saetze" wuerde "verdoppelt alles".
    /// Der Log-Zeitstempel dagegen liegt auf beiden Seiten vor (im CSV als
    /// `date_utc`, an bestehenden Logs als `date`) und ist ueber
    /// Import-Zyklen stabil.
    ///
    /// Sekunden-Granularitaet ist Absicht: der Export schreibt Millisekunden,
    /// eine in der DB liegende `Date` kann feinere Praezision haben. Beim
    /// Roundtrip wuerde ein Sub-Millisekunden-Anteil abgeschnitten, die
    /// Schluessel wichen um Bruchteile ab und der Re-Import wuerde
    /// duplizieren. Zwei Serien derselben Uebung in derselben Sekunde sind
    /// dagegen kein realer Fall.
    private static func logKey(
        sessionStart: Date?,
        logDate: Date?,
        setIndex: Int,
        nameSnapshot: String?
    ) -> String {
        let s = sessionStart.map { Int($0.timeIntervalSince1970) } ?? -1
        let d = logDate.map { Int($0.timeIntervalSince1970) } ?? -1
        let n = nameSnapshot ?? ""
        return "\(s)|\(d)|\(setIndex)|\(n)"
    }

    // MARK: - Pass 2: Meal Items

    /// `meal_items.csv` — analog zu `importLogs`: Dedup ueber den Inhalt
    /// (Eltern-Anker `meal.date` + Katalog-ID/Name/Menge/Einheit), NICHT
    /// ueber die Eltern-Identitaet, aus demselben Grund wie dort (ein
    /// dupliziertes `MealEntry` traegt denselben Inhalt noch einmal ein,
    /// waehrend eine Eltern-ID-basierte Pruefung bei jedem neu angelegten
    /// `MealEntry` leer anliefe und nichts mehr als Duplikat erkennen
    /// wuerde).
    private static func importMealItems(
        csv: Data,
        context: ModelContext,
        idMap: [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        func key(mealDate: Date?, catalogID: String?, name: String, quantity: Double, unit: String) -> String {
            let d = mealDate.map { Int($0.timeIntervalSince1970) } ?? -1
            return "\(d)|\(catalogID ?? "-")|\(name)|\(quantity)|\(unit)"
        }

        let existing = try context.fetch(FetchDescriptor<MealItem>())
        var dupSet = Set<String>()
        for i in existing {
            dupSet.insert(key(
                mealDate: i.meal?.date, catalogID: i.catalogID,
                name: i.nameSnapshot, quantity: i.quantity, unit: i.unitRaw
            ))
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            let mealID = row["meal_id"]
            let meal = idMap[mealID] as? MealEntry
            if !mealID.isEmpty && meal == nil {
                errors.append(.init(line: row.lineNumber, reason: "meal_id \(mealID) not found — importing as orphan"))
            }
            // row.double("quantity") parst jede Zahl, auch
            // 0 oder negativ — der Live-Logging-Pfad
            // (NutritionCalculations.nutrients(for:quantity:unit:)) verlangt
            // `quantity > 0` und ist dafuer getestet (negative Menge -> nil).
            // Ohne denselben Guard hier konnte ein Import eine negative Menge
            // uebernehmen, die die Tagessumme stillschweigend verfaelscht.
            guard let name = row.optionalString("name_snapshot"), !name.isEmpty,
                  let quantity = row.double("quantity"), quantity > 0 else {
                errors.append(.init(line: row.lineNumber, reason: "missing name_snapshot or invalid quantity"))
                continue
            }
            let catalogID = row.optionalString("catalog_id")
            // Key muss mit dem NORMALISIERTEN Unit-Wert
            // gebildet werden (wie `i.unitRaw` bei bestehenden Eintraegen,
            // das immer `FoodUnit.rawValue` ist) — sonst erzeugt ein
            // nicht-kanonischer Rohwert (altes Locale-Kuerzel, Tippfehler)
            // beim Reimport desselben Backups einen anderen Key als beim
            // ersten Import und die Dublette wird nicht erkannt.
            let unit = FoodUnit(rawValue: row["unit"]) ?? .gram
            let dupKey = key(mealDate: meal?.date, catalogID: catalogID, name: name, quantity: quantity, unit: unit.rawValue)
            if dupSet.contains(dupKey) {
                skipped += 1
                continue
            }
            // OFF-01: `known_nutrients` (additiv, Default "alle bekannt") +
            // die Wertespalten — fehlt die Spalte, bleibt es bei "bekannt",
            // was fuer jedes Backup von vor OFF-01 korrekt ist.
            let mask = Self.knownNutrientMask(row["known_nutrients"])
            let nutrients = NutrientValues(
                kcal: NutrientsImport.value(row, key: "kcal_snapshot", bit: 1, mask: mask),
                proteinG: NutrientsImport.value(row, key: "protein_g_snapshot", bit: 2, mask: mask),
                carbsG: NutrientsImport.value(row, key: "carbs_g_snapshot", bit: 4, mask: mask),
                fatG: NutrientsImport.value(row, key: "fat_g_snapshot", bit: 8, mask: mask)
            )
            let item = MealItem(
                catalogID: catalogID, nameSnapshot: name, quantity: quantity,
                unit: unit, nutrients: nutrients, meal: meal
            )
            context.insert(item)
            dupSet.insert(dupKey)
            imported += 1
        }
        return (imported, skipped, errors)
    }

    // MARK: - OFF-01: unbekannte Naehrwerte im Backup

    /// Liest die additive Spalte `known_nutrients` (Bitzmaske: Bit 0 = kcal,
    /// 1 = Protein, 2 = Kohlenhydrate, 3 = Fett). Fehlt sie (Backup von vor
    /// OFF-01) oder ist sie unlesbar, gilt "alle bekannt" — fuer Alt-Backups
    /// exakt richtig, weil dort jeder gespeicherte Wert echter Inhalt ist.
    static func knownNutrientMask(_ raw: String) -> Int {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Int(trimmed) else { return KnownValue.allKnownMask }
        return value & KnownValue.allKnownMask
    }

    // MARK: - Pass 3: PRs

    private static func importPRs(
        csv: Data,
        context: ModelContext,
        idMap: [String: AnyObject]
    ) throws -> (Int, Int, [RowError]) {
        let text = String(data: csv, encoding: .utf8) ?? ""
        let reader: CSVReader
        do { reader = try CSVReader(text) } catch { return (0, 0, [.init(line: 0, reason: "Datei nicht lesbar/korrupt (CSV-Parse fehlgeschlagen)")]) }

        let existing = try context.fetch(FetchDescriptor<PersonalRecordEntry>())
        var dupSet = Set<String>()
        for p in existing {
            dupSet.insert(Self.prKey(date: p.date, name: p.exerciseName, kind: p.kindRaw))
        }

        var errors: [RowError] = []
        var imported = 0
        var skipped  = 0

        for row in reader.rows() {
            guard let date = row.date("date_utc") else {
                errors.append(.init(line: row.lineNumber, reason: "missing date_utc"))
                continue
            }
            let name = ExerciseLegacyNames.canonicalName(for: row["exercise_name"])
            let kind = row["kind"]
            guard !name.isEmpty, !kind.isEmpty else {
                errors.append(.init(line: row.lineNumber, reason: "missing exercise_name or kind"))
                continue
            }
            let key = Self.prKey(date: date, name: name, kind: kind)
            if dupSet.contains(key) {
                skipped += 1
                continue
            }
            let sessionID = row["session_id"]
            let session = idMap[sessionID] as? WorkoutSession
            if !sessionID.isEmpty && session == nil {
                errors.append(.init(line: row.lineNumber, reason: "session_id \(sessionID) not found — importing as orphan"))
            }
            // Wie bei exercise_template_id
            // auf Exercise/ExerciseLog — leer bei WOD-Zeitformat-PRs und bei
            // Backups von vor dieser Phase.
            let exerciseTemplateID: UUID? = row.optionalString("exercise_template_id").flatMap { raw in
                (idMap[raw] as? ExerciseTemplate)?.id ?? UUID(uuidString: raw)
            }

            // Alle vier Felder parsen jede Zahl, auch
            // negative — ein PR kann nie einen negativen Wert/Gewicht/
            // Wdh.-Zaehler haben. Ohne diesen Guard landete ein korrupter
            // Wert unveraendert in PRHistoryView.detailLine (zeigt
            // weightKg/reps/value direkt an, z.B. "-50.00 kg × -3 = ...").
            let value = row.double("value") ?? 0
            let previousValue = row.double("previous_value") ?? 0
            let weightKg = row.double("weight_kg") ?? 0
            let reps = row.int("reps") ?? 0
            guard value >= 0, previousValue >= 0, weightKg >= 0, reps >= 0 else {
                errors.append(.init(line: row.lineNumber, reason: "negative value/previous_value/weight_kg/reps"))
                continue
            }

            let p = PersonalRecordEntry(
                date: date,
                exerciseName: name,
                exerciseTemplateID: exerciseTemplateID,
                kindRaw: kind,
                value: value,
                previousValue: previousValue,
                weightKg: weightKg,
                reps: reps,
                cardioEquipmentRaw: row.optionalString("cardio_equipment"),
                session: session
            )
            context.insert(p)
            dupSet.insert(key)
            imported += 1
        }
        return (imported, skipped, errors)
    }

    private static func prKey(date: Date, name: String, kind: String) -> String {
        "\(Int(date.timeIntervalSince1970))|\(name.lowercased())|\(kind)"
    }

    // MARK: - Helpers

    /// Splitter für die `equipment_preferences` / `dashboard_widgets` /
    /// `hero_metric_slots`-Spalten, die wir als `;`-separated joinen.
    private static func splitMulti(_ raw: String) -> [String] {
        raw.split(separator: ";", omittingEmptySubsequences: true).map(String.init)
    }
}

#endif
