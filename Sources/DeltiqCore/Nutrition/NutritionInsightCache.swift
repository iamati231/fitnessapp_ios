import Foundation

/// Gemerkte KI-Texte zum Ernaehrungstag: einer je Tag, hoechstens `maximumDays` Tage (Review AN1-13).
/// Ein Eintrag ist `[Signatur, Text]`; die Signatur haelt fest, fuer welche Werte, Ziele und Sprache er gilt.
public enum NutritionInsightCache {
    public static let maximumDays = 30

    public static func text(in cache: [String: [String]], day: Int, signature: String) -> String? {
        guard let entry = cache[String(day)], entry.count == 2, entry[0] == signature else { return nil }
        return entry[1]
    }

    public static func storing(
        _ text: String, day: Int, signature: String, in cache: [String: [String]]
    ) -> [String: [String]] {
        var result = cache
        result[String(day)] = [signature, text]
        let others = result.keys.filter { $0 != String(day) }.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
        for key in others.prefix(max(result.count - maximumDays, 0)) {
            result[key] = nil
        }
        return result
    }
}
