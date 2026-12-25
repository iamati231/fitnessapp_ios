import Foundation

/// Regeln fuer eigene Uebungsmedien, gemeinsam fuer Editor, Ablage und Import:
/// ein Backup darf nur Verweise setzen, die die App selbst erzeugen kann.
public enum CustomExerciseMediaRules {
    /// Unterordner von `Documents`.
    public static let directoryName = "custom_exercise_media"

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
