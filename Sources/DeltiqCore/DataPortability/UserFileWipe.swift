import Foundation

/// Loescht fuer „Alles loeschen, auch Sicherungen“ die Dateien mit Nutzerdaten.
/// Nur die aufgezaehlten Namen, nie ganze Systemordner.
public enum UserFileWipe {
    private static let documentItems = [
        "Backups", CustomExerciseMediaRules.directoryName,
        "strength_p0_diag.json", "timed_workout_bg_p0_diag.json",
    ]
    private static let cacheItems = ["exports", "imports", "import-errors.csv"]
    /// Kopie des Datenbestands aus der Zeit vor dem App-Group-Speicher.
    private static let oldStoreItems = ["default.store", "default.store-shm", "default.store-wal"]

    /// Versucht alles und wirft am Ende den ersten Fehler; fehlende Eintraege
    /// sind keiner. `removingOldStore` nur setzen, wenn die App den
    /// App-Group-Speicher benutzt: sonst ist die alte Datei die Datenbank.
    public static func remove(
        documents: URL, caches: URL, applicationSupport: URL,
        removingOldStore: Bool, fileManager: FileManager = .default
    ) throws {
        var targets = documentItems.map { documents.appendingPathComponent($0) }
            + cacheItems.map { caches.appendingPathComponent($0) }
            // Sicherungen am frueheren Ort (siehe `BackupService`) und die eigenen Uebungsmedien.
            + ["Backups", CustomExerciseMediaRules.directoryName].map { applicationSupport.appendingPathComponent($0) }
        if removingOldStore {
            targets += oldStoreItems.map { applicationSupport.appendingPathComponent($0) }
        }
        var firstError: Error?
        for url in targets where fileManager.fileExists(atPath: url.path) {
            do {
                try fileManager.removeItem(at: url)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }
}
