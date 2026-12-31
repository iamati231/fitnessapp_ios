import Foundation

/// Welche Backup-Generationen aus der Rotation fallen.
public enum BackupRetention {

    /// Je Anlass alles jenseits der `limit` juengsten Generationen. Ein gemeinsames
    /// Kontingent liess fuenf Exporte oder Importversuche die Sicherung von vor einem
    /// Reset verdraengen.
    public static func expired<T>(
        _ generations: [T], keeping limit: Int,
        reason: (T) -> BackupFilename.Reason, date: (T) -> Date
    ) -> [T] {
        Dictionary(grouping: generations, by: reason).values.flatMap { group in
            group.sorted { date($0) > date($1) }.dropFirst(limit)
        }
    }
}
