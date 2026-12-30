import Foundation

/// Aus Apple Health importierte Trainings, die der Nutzer geloescht hat. Der Import liest jedes Mal alles; ohne diesen
/// Merker kaeme das Geloeschte beim naechsten Start zurueck (Review TR3-02). Ein Text, damit er in die Sicherung passt.
public enum DeletedHealthWorkouts {

    public static let defaultsKey = "deleted_healthkit_workouts"

    public static func all(in defaults: UserDefaults = .standard) -> Set<String> {
        parse(defaults.string(forKey: defaultsKey) ?? "")
    }

    public static func remember(_ sampleID: String, in defaults: UserDefaults = .standard) {
        merge(sampleID, into: defaults)
    }

    /// Vereinigt mit dem Stand einer Sicherung: was seither geloescht wurde, bleibt geloescht.
    public static func merge(_ stored: String, into defaults: UserDefaults = .standard) {
        let merged = all(in: defaults).union(parse(stored))
        defaults.set(merged.sorted().joined(separator: ","), forKey: defaultsKey)
    }

    private static func parse(_ stored: String) -> Set<String> {
        Set(stored.split(separator: ",").map(String.init))
    }
}
