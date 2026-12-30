import Foundation

/// Prueft, ob eine Sicherung den Bestand ersetzen darf. "Ersetzen" loescht erst alles; fehlt danach eine Tabelle oder
/// ist sie unlesbar, waere sie ohne Meldung weg (Review DA-02).
public enum ReplaceImportPreflight {

    public enum Problem: Equatable, Sendable {
        /// Von meta.json genannt, aber nicht im Archiv.
        case missingFiles([String])
        case unreadableFile(String)
    }

    /// `declaredFiles` ist die Dateiliste aus meta.json. Aeltere Sicherungen haben keine.
    public static func problem(declaredFiles: [String]?, files: [String: Data]) -> Problem? {
        let missing = (declaredFiles ?? []).filter { files[$0] == nil }.sorted()
        if !missing.isEmpty { return .missingFiles(missing) }

        let unreadable = files.keys.sorted().first { name in
            // "._x.csv": Begleitdateien, die macOS beim erneuten Zippen anlegt.
            name.hasSuffix(".csv") && !name.hasPrefix(".") && reader(files[name]) == nil
        }
        return unreadable.map { .unreadableFile($0) }
    }

    /// true, wenn profile.csv eine Datenzeile hat, daraus aber kein Profil entstanden ist.
    public static func profileWasLost(profileCSV: Data?, importedProfiles: Int) -> Bool {
        guard importedProfiles == 0, let reader = reader(profileCSV) else { return false }
        return !reader.rows().isEmpty
    }

    private static func reader(_ data: Data?) -> CSVReader? {
        guard let data, let text = String(data: data, encoding: .utf8) else { return nil }
        return try? CSVReader(text)
    }
}
