import Foundation

/// Grenzen fuer den Inhalt eines Import-ZIPs. Der Import liest jede entpackte
/// Datei ganz in den Speicher und merkt sie sich nur unter ihrem Dateinamen.
public enum ImportArchiveCheck {

    /// Weit ueber jeder echten Sicherung, die nur aus Tabellen besteht.
    public static let maxFileSize: UInt64 = 50 * 1024 * 1024
    public static let maxTotalSize: UInt64 = 150 * 1024 * 1024

    public enum Problem: Equatable {
        case tooLarge
        case duplicateName(String)
    }

    /// `entries`: Pfad im Archiv und entpackte Groesse jeder Datei.
    public static func problem(in entries: [(path: String, size: UInt64)]) -> Problem? {
        var total: UInt64 = 0
        var names = Set<String>()
        for entry in entries {
            guard entry.size <= maxFileSize else { return .tooLarge }
            total += entry.size
            guard total <= maxTotalSize else { return .tooLarge }

            // Nur was der Import wirklich liest: Ordner-Kopien und
            // macOS-Beiwerk bleiben aussen vor.
            let parts = entry.path.split(separator: "/")
            guard let name = parts.last.map(String.init),
                  name == "meta.json" || name.hasSuffix(".csv"),
                  !parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) else { continue }
            guard names.insert(name).inserted else { return .duplicateName(name) }
        }
        return nil
    }
}
