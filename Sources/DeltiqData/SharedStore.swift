#if canImport(SwiftData)
import Foundation
import CoreData
import SwiftData
import DeltiqCore

/// App-Group-geteilter SwiftData-Store, damit die Widget-Extension
/// (interaktives Wasser-Widget) denselben Datenbestand lesen + beschreiben
/// kann wie die App.
///
/// **Migrations-Strategie (einmalig, verlustfrei):**
/// Vor DEL-216 lag der Store am SwiftData-Default-Pfad
/// (`Application Support/default.store`). Beim ersten App-Start nach dem
/// Update kopiert `makeAppContainer()` die Store-Dateien in den App-Group-
/// Container. Die Originale werden NIEMALS geloescht — sie bleiben als
/// Rollback-Sicherung liegen (Lehre aus dem DEL-182/188-Datenverlust).
///
/// **Widget-Disziplin:** Das Widget oeffnet den Group-Store ausschliesslich,
/// wenn er bereits existiert (`widgetContainer()` gibt sonst nil). Wuerde
/// das Widget den Store selbst anlegen (z.B. direkt nach einem App-Update,
/// bevor die App je lief), saehe die App beim naechsten Start einen
/// existierenden — aber LEEREN — Group-Store und wuerde die Migration
/// ueberspringen: Bestandsdaten waeren scheinbar weg.
///
/// Ausserdem oeffnet es ihn nur, wenn die App ihn schon mit demselben
/// Datenmodell geoeffnet hat (`StoreSchemaMarker`): eine Schema-Migration
/// laeuft nie zuerst im Widget-Prozess.
public enum SharedStore {

    /// Muss mit der App Group im Apple Developer Portal + beiden
    /// .entitlements-Dateien uebereinstimmen.
    public static let appGroupIdentifier = "group.com.deltiq.Deltiq"

    /// WidgetKind des Wasser-Widgets — geteilt zwischen App
    /// (`WidgetCenter.reloadTimelines(ofKind:)`) und Widget-Extension
    /// (`StaticConfiguration(kind:)`), damit die Strings nie divergieren.
    public static let waterWidgetKind = "WaterTrackerWidget"

    /// WidgetKind des Makro-Fortschritts-Widgets (P1) — gleiches Prinzip wie
    /// `waterWidgetKind`: EINE Konstante, geteilt zwischen App
    /// (`AddMealView.reloadMacroWidget`) und Widget-Extension
    /// (`MacroProgressWidget`'s `StaticConfiguration(kind:)`), damit die
    /// Strings nie divergieren (ein Tippfehler hier wuerde den
    /// Timeline-Refresh nach dem Speichern einer Mahlzeit lautlos verfehlen).
    public static let macroWidgetKind = "MacroProgressWidget"

    private static let storeFileName = "default.store"

    /// Ziel-URL des Stores im App-Group-Container. nil, wenn der Prozess
    /// kein App-Group-Entitlement traegt (z.B. unsignierter Simulator-
    /// CI-Build mit CODE_SIGNING_ALLOWED=NO).
    public static var groupStoreURL: URL? {
        guard let base = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else { return nil }
        return base
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(storeFileName)
    }

    // MARK: - App-Seite

    /// Container fuer die App: migriert bei Bedarf den Default-Store in den
    /// Group-Container und oeffnet ihn dort. Faellt ohne App-Group-Zugriff
    /// (oder bei Group-Container-Fehlern) auf den bisherigen Default-Store
    /// zurueck — Verhalten dann identisch zu vor DEL-216.
    /// Zustand des geoeffneten Stores. Wird von `makeAppContainer()`
    /// gesetzt und von `BackupService` gelesen.
    public enum Health: Equatable, Sendable {
        /// Group-Store offen — Normalfall.
        case ok
        /// Kein App-Group-Zugriff (Entitlement fehlt, z.B. unsignierter
        /// CI-Build) ODER es gab noch nie einen Group-Store. Der Default-Store
        /// ist hier die EINZIGE Wahrheit, also unbedenklich.
        case legacyStoreOnly
        /// Der Group-Store EXISTIERT, liess sich aber nicht oeffnen, und die
        /// App laeuft ersatzweise auf dem alten Default-Store. Das ist ein
        /// Notzustand: der alte Store ist auf dem Stand des Migrationstags
        /// eingefroren, der Nutzer sieht also veraltete Daten.
        case fellBackAfterGroupStoreFailure(String)
    }

    /// Produktiv nur schreibend aus `makeAppContainer()`. Kein Concurrency-
    /// Schutz noetig: gesetzt genau einmal beim App-Start, bevor irgendetwas
    /// anderes laeuft.
    ///
    /// Settings-Epic Phase 6 (DI-Seam fuer BL-03/"fehlgeschlagene Sicherung"):
    /// `internal(set)` statt `private(set)` — `@testable import DeltiqData`
    /// kann `health` damit gezielt auf `.fellBackAfterGroupStoreFailure`
    /// setzen, um `BackupService.store`s `BackupError.storeUnhealthy`-Pfad zu
    /// testen, ohne echten App-Group-Fehler provozieren zu muessen. Bleibt
    /// ausserhalb des Moduls weiterhin nicht von aussen beschreibbar (kein
    /// `public(set)`) — kein globaler Architekturumbau, nur ein gezielter Test-Zugriff.
    public internal(set) static var health: Health = .legacyStoreOnly

    /// Tabellen und Felder dieses Builds; App und Widget rechnen dasselbe aus.
    static var schemaFingerprint: String? {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: AppSchema.types) else { return nil }
        return model.entityVersionHashesByName
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.base64EncodedString())" }
            .joined(separator: "\n")
    }

    public static func makeAppContainer() -> ModelContainer {
        let schema = Schema(AppSchema.types)

        if let groupURL = groupStoreURL {
            let groupStoreExisted = FileManager.default.fileExists(atPath: groupURL.path)
            guard migrateDefaultStoreIfNeeded(to: groupURL) else {
                // Eine Kopie der Store-Dateien ist fehlgeschlagen -
                // `oldURL` enthaelt nachweislich echte Nutzerdaten (sonst waere
                // die Migration bereits erfolgreich/No-Op zurueckgekehrt), aber
                // sie liessen sich nicht an `groupURL` kopieren. Hier darf NIE
                // ein neuer, leerer Store geoeffnet/angelegt werden - Fallback
                // auf den unveraenderten Alt-Store (Code unten, identisch zum
                // bestehenden Oeffnen-Fehlschlag-Pfad), als Notzustand markiert.
                health = .fellBackAfterGroupStoreFailure(
                    "migrateDefaultStoreIfNeeded: Kopie der Store-Dateien fehlgeschlagen"
                )
                return makeLegacyContainer(schema: schema)
            }
            do {
                let config = ModelConfiguration(schema: schema, url: groupURL)
                let container = try ModelContainer(for: schema, configurations: config)
                health = .ok
                if let fingerprint = schemaFingerprint {
                    StoreSchemaMarker.record(fingerprint, forStoreAt: groupURL)
                }
                return container
            } catch {
                // Hier stand vorher "die Default-Store-Originale wurden
                // nie angefasst, also kein Datenverlust" — und der Fallback lief
                // stillschweigend. Das Argument gilt nur fuer den AUGENBLICK der
                // Migration. Danach ist der Group-Store die Wahrheit und der
                // Default-Store auf dem Migrationstag eingefroren.
                //
                // Faellt die App also spaeter still zurueck, sieht der Nutzer
                // Wochen alte Daten ohne jeden Hinweis. Und mit dem
                // automatischen Backup wuerde dieser veraltete Stand
                // beim naechsten Hintergrund-Wechsel als neue Generation
                // weggeschrieben und ueber die Rotation die guten Generationen
                // verdraengen — aus einem behebbaren Oeffnen-Fehler wuerde
                // damit endgueltiger Datenverlust.
                //
                // Deshalb: Der Fallback bleibt (die App soll benutzbar sein und
                // nicht in eine Crash-Schleife laufen), aber er ist ab jetzt als
                // Notzustand MARKIERT. `BackupService` schreibt in diesem
                // Zustand nichts mehr, und die Bedingung ist damit reversibel.
                //
                // Wichtig ist die Unterscheidung: existierte der Group-Store
                // vorher NICHT, ist ein Oeffnen-Fehler harmlos (frische
                // Installation, nichts zu verlieren) — dann bleibt es beim
                // gutartigen `legacyStoreOnly`.
                health = groupStoreExisted
                    ? .fellBackAfterGroupStoreFailure(String(describing: error))
                    : .legacyStoreOnly
            }
        } else {
            health = .legacyStoreOnly
        }

        return makeLegacyContainer(schema: schema)
    }

    private static func makeLegacyContainer(schema: Schema) -> ModelContainer {
        do {
            return try ModelContainer(for: schema)
        } catch {
            // Gleiches Crash-Verhalten wie `.modelContainer(for:)` vorher —
            // ohne Store ist die App funktionsunfaehig.
            fatalError("SharedStore: ModelContainer creation failed: \(error)")
        }
    }

    /// Einmalige Kopie der Store-Dateien an den Group-Pfad. No-op (`true`),
    /// wenn der Group-Store schon existiert oder es keinen Alt-Store gibt
    /// (frische Installation — SwiftData legt den Store dann direkt am
    /// Group-Pfad an). `false`, wenn ein echter Alt-Store existierte, aber
    /// eine der Kopien fehlschlug — der Aufrufer darf dann NICHT einen (leeren)
    /// Container an `groupURL` oeffnen/anlegen.
    ///
    /// Reihenfolge bewusst: erst Sidecars (-shm/-wal), die Haupt-Datei
    /// ZULETZT. Existenz der Haupt-Datei ist das "Migration fertig"-Signal —
    /// bricht die Kopie vorher ab, wird beim naechsten Start sauber neu
    /// angesetzt (stale Sidecar-Reste werden vorab entfernt).
    private static func migrateDefaultStoreIfNeeded(to groupURL: URL) -> Bool {
        let oldURL = URL.applicationSupportDirectory.appendingPathComponent(storeFileName)
        return migrateStore(from: oldURL, to: groupURL)
    }

    /// DI-Seam fuer Tests (analog zum `health`-Testzugriff oben): `from`/`to`
    /// explizit statt hartcodiertem `applicationSupportDirectory`, damit ein
    /// echter Kopierfehlschlag mit kontrollierten Temp-URLs reproduzierbar ist.
    static func migrateStore(from oldURL: URL, to groupURL: URL) -> Bool {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: groupURL.path) else { return true }

        try? fm.createDirectory(
            at: groupURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        guard fm.fileExists(atPath: oldURL.path) else { return true }

        do {
            for suffix in ["-shm", "-wal"] {
                let from = URL(fileURLWithPath: oldURL.path + suffix)
                let to = URL(fileURLWithPath: groupURL.path + suffix)
                try? fm.removeItem(at: to)
                if fm.fileExists(atPath: from.path) {
                    // Ohne `-wal` fehlten die juengsten Aenderungen: ein Fehler zaehlt
                    // wie bei der Haupt-Datei.
                    try fm.copyItem(at: from, to: to)
                }
            }
            try fm.copyItem(at: oldURL, to: groupURL)
            return true
        } catch {
            // Keine (partielle) Zieldatei zuruecklassen - die wuerde
            // den `fileExists`-Gate oben beim naechsten Start faelschlich als
            // "schon migriert" blockieren und den Fehlschlag dauerhaft maskieren.
            for suffix in ["", "-shm", "-wal"] {
                try? fm.removeItem(at: URL(fileURLWithPath: groupURL.path + suffix))
            }
            return false
        }
    }

    // MARK: - Widget-Seite

    /// Container fuer die Widget-Extension. Gibt nil zurueck, wenn der
    /// Group-Store (noch) nicht existiert oder die App ihn noch nicht mit
    /// diesem Datenmodell geoeffnet hat — das Widget zeigt dann einen
    /// "App einmal oeffnen"-Hinweis und legt insbesondere KEINEN leeren
    /// Store an (siehe Type-Doc oben).
    public static func widgetContainer() -> ModelContainer? {
        guard let groupURL = groupStoreURL,
              FileManager.default.fileExists(atPath: groupURL.path)
        else { return nil }
        // Ohne berechenbare Kennung (nil) bleibt es beim Oeffnen wie bisher.
        if let fingerprint = schemaFingerprint,
           !StoreSchemaMarker.matches(fingerprint, storeAt: groupURL) {
            return nil
        }
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(schema: schema, url: groupURL)
        return try? ModelContainer(for: schema, configurations: config)
    }
}
#endif
