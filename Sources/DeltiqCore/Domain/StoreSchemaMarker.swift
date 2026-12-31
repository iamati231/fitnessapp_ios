import Foundation

/// Merkzettel neben der Store-Datei: mit welchem Datenmodell die App den Store zuletzt
/// geoeffnet hat. Das Widget oeffnet ihn nur, wenn das zu seinem eigenen Modell passt -
/// sonst liefe eine Migration zuerst im Widget-Prozess (Review OB-06).
public enum StoreSchemaMarker {

    private static func url(forStoreAt storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent().appendingPathComponent("schema-fingerprint.txt")
    }

    /// Nach erfolgreichem Oeffnen in der App.
    public static func record(_ fingerprint: String, forStoreAt storeURL: URL) {
        try? fingerprint.write(to: url(forStoreAt: storeURL), atomically: true, encoding: .utf8)
    }

    public static func matches(_ fingerprint: String, storeAt storeURL: URL) -> Bool {
        (try? String(contentsOf: url(forStoreAt: storeURL), encoding: .utf8)) == fingerprint
    }
}
