#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Automatische Backup-Generationen.
///
/// **Rotation.** Je Anlass (automatisch, manuell, vor Import, vor Reset) werden die
/// `maxGenerations` jüngsten Generationen behalten, aeltere fallen raus. Grund
/// fuer mehrere Generationen statt einer: eine stille Datenkorruption faellt oft
/// erst Tage spaeter auf, und ein einzelnes Backup waere dann schon mit dem
/// kaputten Stand ueberschrieben.
public enum BackupService {

    /// Gruende, aus denen der Service bewusst NICHT sichert.
    public enum BackupError: Error, LocalizedError {
        /// Die App laeuft auf dem eingefrorenen Alt-Store (siehe
        /// `SharedStore.Health`). Ein Backup waere eine Momentaufnahme
        /// veralteter Daten.
        case storeUnhealthy(String)

        public var errorDescription: String? {
            switch self {
            case .storeUnhealthy(let detail):
                return "Backup abgebrochen: die App laeuft auf einem Ersatz-Datenspeicher, "
                    + "der Stand ist moeglicherweise veraltet. Grund: \(detail)"
            }
        }
    }

    public static let maxGenerations = 5

    /// Beschreibt eine Generation, wie sie die Restore-UI anzeigt.
    public struct Generation: Identifiable, Sendable, Equatable {
        public let url: URL
        public let createdAt: Date
        public let byteCount: Int
        /// Zeilen ueber alle CSV-Dateien — grobe, aber verstaendliche
        /// Groessenangabe ("1.240 Datensaetze").
        public let rowCount: Int
        /// Ausloeser: automatisch, manuell oder Sicherung vor einem Import.
        public let reason: Reason

        public var id: URL { url }

        public init(url: URL, createdAt: Date, byteCount: Int, rowCount: Int, reason: Reason) {
            self.url = url
            self.createdAt = createdAt
            self.byteCount = byteCount
            self.rowCount = rowCount
            self.reason = reason
        }
    }

    /// Warum eine Generation entstanden ist. Steckt im Dateinamen, damit die
    /// Zuordnung auch ohne Manifest funktioniert — Schema und Parser liegen in
    /// `DeltiqCore.BackupFilename`, wo sie ohne SwiftData getestet sind.
    public typealias Reason = BackupFilename.Reason

    // MARK: - Pfade

    /// `Documents/Backups`. Wird bei Bedarf angelegt.
    ///
    /// Lag vorher in `Application Support`. Das ist der technisch
    /// korrekte Ort fuer App-verwaltete Daten — aber fuer den Nutzer
    /// unsichtbar und unerreichbar. Genau das war die Beschwerde: die
    /// automatischen Backups existierten, man kam nur nicht an sie heran, und
    /// ein Backup, an das man im Ernstfall nicht herankommt, ist keins.
    ///
    /// `Documents` erscheint zusammen mit `UIFileSharingEnabled` +
    /// `LSSupportsOpeningDocumentsInPlace` (Info.plist) in der Dateien-App
    /// unter "Auf meinem iPhone → Deltiq". Von dort kann der Nutzer eine
    /// Generation per Drag nach iCloud Drive ziehen, in eine Mail haengen oder
    /// auf den Rechner kopieren — ohne die App zu oeffnen und ohne Export-Flow.
    ///
    /// Zweiter Effekt, der hier mehr wiegt als die Sichtbarkeit: `Documents`
    /// ist im iCloud-/Finder-Geraetebackup enthalten. Damit ueberleben die
    /// Generationen erstmals einen Geraeteverlust — der Fall, gegen den
    /// `Application Support` zwar half (Deinstallation ausgenommen), aber der
    /// App-Group-Container ausdruecklich nicht.
    ///
    /// `nil`
    /// (Default) aendert nichts — `backupsDirectory()` nutzt weiterhin den
    /// echten `Documents/Backups`-Pfad. `@testable import DeltiqData`
    /// kann hier ein temporaeres Test-Verzeichnis setzen (z.B. eines, dessen
    /// Berechtigungen oder Existenz gezielt manipuliert werden), um Lade-/
    /// Loeschfehler reproduzierbar zu testen, ohne den echten Documents-Pfad
    /// anzufassen. Kein globaler Architekturumbau — ein einzelner Override-Punkt.
    static var backupsDirectoryOverride: URL?

    public static func backupsDirectory() throws -> URL {
        let base = backupsDirectoryOverride
            ?? URL.documentsDirectory.appendingPathComponent("Backups", isDirectory: true)
        if !FileManager.default.fileExists(atPath: base.path) {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        }
        adoptLegacyGenerationsIfAny(into: base)
        return base
    }

    /// Holt Generationen vom alten `Application Support`-Pfad ab.
    ///
    /// Nur fuer Entwickler- und TestFlight-Zwischenstaende relevant; in der
    /// Breite hat nie jemand Backups am alten Ort gehabt. Bewusst `move` und
    /// nicht `copy`: sonst haette der Nutzer zwei Saetze Generationen, von
    /// denen die Rotation nur einen pflegt. Fehler werden geschluckt — ein
    /// misslungener Umzug darf das Anlegen neuer Backups nicht blockieren.
    private static func adoptLegacyGenerationsIfAny(into destination: URL) {
        let fm = FileManager.default
        let legacy = URL.applicationSupportDirectory.appendingPathComponent("Backups", isDirectory: true)
        guard fm.fileExists(atPath: legacy.path) else { return }
        let entries = (try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where BackupFilename.parse(entry.lastPathComponent) != nil {
            let target = destination.appendingPathComponent(entry.lastPathComponent)
            guard !fm.fileExists(atPath: target.path) else { continue }
            try? fm.moveItem(at: entry, to: target)
        }
        // Leeres Alt-Verzeichnis aufraeumen; schlaegt fehl solange noch etwas
        // drinliegt, was genau richtig ist.
        try? fm.removeItem(at: legacy)
    }

    // MARK: - Erzeugen

    /// Erzeugt eine neue Generation und raeumt anschliessend auf.
    @discardableResult
    public static func createBackup(
        context: ModelContext,
        reason: Reason,
        appVersion: String = "—",
        now: Date = Date()
    ) throws -> Generation {
        let bundle = try DataExportService.makeExport(context: context, appVersion: appVersion)
        return try store(bundle: bundle, reason: reason, now: now)
    }

    /// Fuer User-initiierte
    /// Aufrufe (manueller Export, "Jetzt sichern", Vorab-Sicherung vor
    /// Import/Reset) — haelt den Main-Thread waehrend ZIP-Kompression +
    /// Schreiben/Rotieren der Generation responsiv. `createBackup` (oben)
    /// bleibt fuer den automatischen Hintergrund-Lauf
    /// (`runAutomaticBackupIfDue`) unveraendert synchron — dort ist das
    /// gewollt (siehe dortiger Kommentar).
    @MainActor
    @discardableResult
    public static func createBackupAsync(
        context: ModelContext,
        reason: Reason,
        appVersion: String = "—",
        now: Date = Date()
    ) async throws -> Generation {
        let bundle = try await DataExportService.makeExportAsync(context: context, appVersion: appVersion)
        // `store` beruehrt weder `context` noch ein lebendes SwiftData-
        // Objekt (nur Dateisystem-I/O auf dem bereits fertigen, Sendable
        // `bundle`) — sicher per `Task.detached`.
        return try await Task.detached {
            try store(bundle: bundle, reason: reason, now: now)
        }.value
    }

    /// Legt ein SCHON ERZEUGTES Export-Bundle als Generation ab.
    ///
    /// Getrennt von `createBackup`, damit der manuelle Export in den
    /// Einstellungen seine Daten nicht zweimal aufbauen muss: er teilt das ZIP
    /// per Share-Sheet UND hinterlegt es hier als dauerhafte Generation. Vorher
    /// war ein manueller Export fluechtig — lag der User ihn nicht selbst
    /// irgendwohin, war er weg.
    @discardableResult
    public static func store(
        bundle: DataExportBundle,
        reason: Reason,
        now: Date = Date()
    ) throws -> Generation {
        // Nichts schreiben, wenn die App auf dem eingefrorenen
        // Alt-Store laeuft. Sonst wandert ein Wochen alter Stand als neue
        // Generation in die Rotation und verdraengt die guten — aus einem
        // behebbaren Oeffnen-Fehler wuerde endgueltiger Datenverlust.
        // Gilt fuer JEDEN Grund, auch manuell und preImport: solange
        // ungeklaert ist, welcher Store die Wahrheit haelt, ist ein Backup
        // keine Sicherung, sondern eine Faelschung.
        if case .fellBackAfterGroupStoreFailure(let reason) = SharedStore.health {
            throw BackupError.storeUnhealthy(reason)
        }
        let dir = try backupsDirectory()
        let url = dir.appendingPathComponent(BackupFilename.make(reason: reason, at: now))

        // Atomar schreiben: erst in eine Temp-Datei derselben Partition, dann
        // umbenennen. Ein abgebrochener Schreibvorgang darf keine halbe
        // ZIP-Datei hinterlassen, die spaeter als gueltiges Backup angeboten
        // wird.
        let tmp = dir.appendingPathComponent("_writing_\(UUID().uuidString).tmp")
        try bundle.data.write(to: tmp, options: .atomic)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.moveItem(at: tmp, to: url)

        // Die neue Generation liegt ab hier bereits sicher auf der Platte.
        // Aufraeumen ist best-effort (siehe pruneOldGenerations) — ein
        // Fehlschlag hier (z.B. ein transienter Lesefehler beim Auflisten
        // alter Generationen) darf ein bereits erfolgreiches Backup nicht
        // nachtraeglich als fehlgeschlagen melden.
        try? pruneOldGenerations(keeping: maxGenerations)

        return Generation(
            url: url,
            createdAt: now,
            byteCount: bundle.data.count,
            rowCount: bundle.totalRows,
            reason: reason
        )
    }

    // MARK: - Auflisten

    /// Alle vorhandenen Generationen, jüngste zuerst.
    ///
    /// Der Zeitstempel kommt aus dem Dateinamen und nicht aus den
    /// Datei-Attributen: ein Kopiervorgang (Geraetewechsel, iCloud-Sync)
    /// veraendert `creationDate`, den Namen aber nicht.
    public static func listGenerations() throws -> [Generation] {
        let dir = try backupsDirectory()
        // `try`, nicht `try?` — ein
        // echter Lesefehler (Berechtigung entzogen, Datentraeger-Problem) muss
        // bis zur UI durchgereicht werden. `backupsDirectory()` legt das
        // Verzeichnis bereits an, falls es fehlt; eine "leere Liste, weil
        // noch nie gesichert wurde" kommt also nie hierueber zustande —
        // dieser Aufruf scheitert nur, wenn danach wirklich etwas kaputt ist.
        let urls = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey]
        )

        var result: [Generation] = []
        for url in urls where url.pathExtension.lowercased() == BackupFilename.fileExtension {
            guard let parsed = BackupFilename.parse(url.lastPathComponent) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            result.append(Generation(
                url: url,
                createdAt: parsed.date,
                byteCount: size,
                // Zeilenzahl steht nicht im Namen; die Restore-UI zeigt sie
                // erst, wenn das ZIP fuer die Vorschau gelesen wird.
                rowCount: 0,
                reason: parsed.reason
            ))
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    /// Loescht je Anlass die aeltesten Generationen, bis nur noch `keeping` übrig
    /// sind. Zusaetzlich werden liegengebliebene `_writing_*.tmp`-Reste entfernt.
    public static func pruneOldGenerations(keeping: Int) throws {
        let dir = try backupsDirectory()
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for leftover in all where leftover.lastPathComponent.hasPrefix("_writing_") {
            try? FileManager.default.removeItem(at: leftover)
        }

        let expired = BackupRetention.expired(
            try listGenerations(), keeping: keeping, reason: \.reason, date: \.createdAt
        )
        for old in expired {
            try? FileManager.default.removeItem(at: old.url)
        }
    }

    public static func delete(_ generation: Generation) throws {
        try FileManager.default.removeItem(at: generation.url)
    }

    // MARK: - Automatischer Lauf

    /// UserDefaults-Key des letzten automatischen Backups.
    ///
    /// Bewusst NICHT in der `SettingsPortability`-Whitelist: der Zeitpunkt
    /// beschreibt den Zustand DIESES Geraets. Wuerde er mitwandern, haette ein
    /// frisch eingerichtetes Geraet einen Stempel von gestern und wuerde
    /// glauben, es sei schon gesichert.
    public static let lastAutoBackupKey = "backup.lastAutomaticAt"

    /// Meldung des letzten fehlgeschlagenen automatischen Laufs; die
    /// Sicherungsliste zeigt sie, ein gelungener Lauf loescht sie.
    public static let lastAutoBackupErrorKey = "backup.lastAutomaticError"

    /// Erzeugt eine automatische Generation, falls faellig. Wird beim Wechsel
    /// der App in den Hintergrund gerufen — dort ist ein kurzer, synchroner
    /// Schreibvorgang unkritisch und der Zustand gerade konsistent. Ausnahme ist
    /// ein laufender Import: Er haelt Loeschungen und halbe Daten ungespeichert im
    /// selben Kontext.
    ///
    /// Fehler werden nicht geworfen: ein fehlgeschlagenes Hintergrund-
    /// Backup darf niemals den App-Lifecycle stoeren. Die Meldung wird gemerkt
    /// (`lastAutoBackupErrorKey`) und der Zeitstempel nicht gesetzt, sodass der
    /// naechste Versuch erneut greift.
    ///
    /// - Returns: die erzeugte Generation, oder `nil` wenn nichts faellig war
    ///   bzw. der Versuch fehlschlug.
    @MainActor
    @discardableResult
    public static func runAutomaticBackupIfDue(
        context: ModelContext,
        now: Date = Date(),
        defaults: UserDefaults = .standard,
        appVersion: String = "—"
    ) -> Generation? {
        // Frueh raus, wenn die App auf dem Ersatz-Store laeuft. `store`
        // wuerde ohnehin werfen, aber dann waeren Fetch, CSV-Bau und ZIP schon
        // umsonst gelaufen. Der Zeitstempel bleibt absichtlich ungesetzt, damit
        // der naechste Hintergrund-Wechsel es erneut versucht, sobald der
        // Store wieder gesund ist.
        if case .fellBackAfterGroupStoreFailure = SharedStore.health { return nil }
        if DataImportService.isImporting { return nil }

        let stored = defaults.double(forKey: lastAutoBackupKey)
        let lastBackupAt: Date? = stored > 0 ? Date(timeIntervalSince1970: stored) : nil

        guard BackupSchedule.shouldCreateBackup(
            lastBackupAt: lastBackupAt,
            now: now,
            hasData: hasUserData(in: context)
        ) else { return nil }

        do {
            let generation = try createBackup(
                context: context,
                reason: .automatic,
                appVersion: appVersion,
                now: now
            )
            defaults.set(now.timeIntervalSince1970, forKey: lastAutoBackupKey)
            defaults.removeObject(forKey: lastAutoBackupErrorKey)
            return generation
        } catch {
            defaults.set(error.localizedDescription, forKey: lastAutoBackupErrorKey)
            return nil
        }
    }

    /// Gibt es etwas zu sichern? Nicht nur Trainings: auch wer nur Ernaehrung,
    /// Wasser oder Koerpermasse erfasst, braucht eine Sicherung. Vor dem
    /// Onboarding ist alles leer, dann entsteht keine leere Generation.
    private static func hasUserData(in context: ModelContext) -> Bool {
        func hasAny<T: PersistentModel>(_ type: T.Type) -> Bool {
            var descriptor = FetchDescriptor<T>()
            descriptor.fetchLimit = 1
            return ((try? context.fetchCount(descriptor)) ?? 0) > 0
        }
        return hasAny(UserBodyProfile.self) || hasAny(WorkoutSession.self)
            || hasAny(BodyMeasurement.self) || hasAny(MealEntry.self) || hasAny(WaterEntry.self)
    }

}
#endif
