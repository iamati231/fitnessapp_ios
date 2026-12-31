import Foundation

/// Strichcode eines Produkts (EAN/UPC), vergleichbar gemacht: nur Ziffern, ohne fuehrende
/// Nullen, weil dieselbe UPC je nach Quelle mit oder ohne Null davor kommt (Review AN1-08).
public enum ProductCode {
    /// `nil`, wenn `raw` kein Strichcode ist (zum Beispiel die Ersatz-ID eines Suchtreffers).
    public static func normalized(_ raw: String) -> String? {
        let digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        let stripped = String(digits.drop(while: { $0 == "0" }))
        return stripped.isEmpty ? nil : stripped
    }
}
