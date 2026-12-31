import Foundation

/// Audit S7-02: ein zum Ruhetag gemachter Tag behaelt seinen Namen. Ist das nur der Platzhalter
/// "Tag N" und hat der Nutzer nichts eigenes eingetragen, traegt er stattdessen den Ruhetag-Titel.
/// Nur der Titel weicht ab, die gespeicherten Namen bleiben.
public enum RestDayTitle {
    public static func replacesPlaceholder(
        type: DayType, name: String, customName: String?, localizationKey: String?
    ) -> Bool {
        type == .rest
            && ((localizationKey ?? "").isEmpty || localizationKey?.hasPrefix(DefaultDayName.numberedKeyPrefix) == true)
            && ((customName ?? "").isEmpty || customName == name)
            && name.range(of: #"^Tag [0-9]+$"#, options: .regularExpression) != nil
    }
}
