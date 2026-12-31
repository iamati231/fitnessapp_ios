import Foundation

/// Namen, die die App neuen Trainingstagen selbst gibt. `name` bleibt der deutsche Anker (Teil des Rekord-Schluessels),
/// angezeigt wird der Katalog-Eintrag des Schluessels; die Nummer steht hinter "#" (siehe `resolveDayLocalizationKey`).
public enum DefaultDayName {
    public static let rest = (name: "Ruhetag", localizationKey: "day.restDay.title")
    public static let numberedKeyPrefix = "planEditor.day.numbered#"

    /// Erste freie Nummer unter den schon vergebenen Namen.
    public static func numbered(taken: Set<String>) -> (name: String, localizationKey: String) {
        var number = 1
        while taken.contains("Tag \(number)") { number += 1 }
        return ("Tag \(number)", numberedKeyPrefix + String(number))
    }
}
