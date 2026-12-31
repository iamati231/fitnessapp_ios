import Foundation

/// Regeln fuer eigene Uebungsmedien, gemeinsam fuer Editor, Ablage und Import:
/// ein Backup darf nur Verweise setzen, die die App selbst erzeugen kann.
public enum CustomExerciseMediaRules {
    /// Unterordner von `Application Support` (frueher `Documents`, siehe `moveFiles`).
    public static let directoryName = "custom_exercise_media"

    /// Review PL2-15: die Dateien lagen in `Documents` und damit in der Dateien-App, wo man sie beim Aufraeumen
    /// loeschen konnte. Verschiebt sie nach `target`. Ueberschreibt nichts; was sich nicht verschieben laesst, bleibt
    /// liegen. Entfernt wird nur der leere alte Ordner.
    public static func moveFiles(from legacy: URL, to target: URL, fileManager: FileManager = .default) {
        guard let names = try? fileManager.contentsOfDirectory(atPath: legacy.path) else { return }
        try? fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        for name in names {
            let destination = target.appendingPathComponent(name)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            try? fileManager.moveItem(at: legacy.appendingPathComponent(name), to: destination)
        }
        if (try? fileManager.contentsOfDirectory(atPath: legacy.path))?.isEmpty == true {
            try? fileManager.removeItem(at: legacy)
        }
    }

    /// `<UUID>.<Endung>`, wie `CustomExerciseMediaStore` die Dateien benennt.
    public static func isValidFilename(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil else { return false }
        let ext = parts[1]
        return (1...10).contains(ext.count) && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// Nur YouTube-Shorts, wie im Editor angeboten.
    public static func isSupportedYouTubeURL(_ text: String) -> Bool {
        guard let url = URL(string: text),
              let host = url.host?.lowercased(),
              ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(host) else { return false }
        return url.path.hasPrefix("/shorts/")
    }
}
