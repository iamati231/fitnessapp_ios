import Foundation

/// Namen, die die App neuen Trainingstagen selbst gibt. `name` bleibt der deutsche Anker (Teil des Rekord-Schluessels),
/// angezeigt wird der Katalog-Eintrag des Schluessels; die Nummer steht hinter "#" (siehe `resolveDayLocalizationKey`).
public enum DefaultDayName {
    public static let rest = (name: "Ruhetag", localizationKey: "day.restDay.title")
    public static let numberedKeyPrefix = "planEditor.day.numbered#"

    /// Namen spontaner Tage ohne Plan (frueher auch "Spontanes Workout").
    public static let adHocNames: Set<String> = ["Spontanes Training", "Spontanes Workout"]

    /// Hat die App den Namen selbst vergeben? Dann bleibt er uebersetzbar statt eigener Name zu werden.
    public static func isAppGiven(name: String, localizationKey: String?, isInPlan: Bool) -> Bool {
        localizationKey?.hasPrefix(numberedKeyPrefix) == true || (!isInPlan && adHocNames.contains(name))
    }

    /// Erste freie Nummer unter den schon vergebenen Namen.
    public static func numbered(taken: Set<String>) -> (name: String, localizationKey: String) {
        var number = 1
        while taken.contains("Tag \(number)") { number += 1 }
        return ("Tag \(number)", numberedKeyPrefix + String(number))
    }
}
