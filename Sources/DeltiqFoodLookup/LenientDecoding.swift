import Foundation

/// Open Food Facts liefert Zahlen gelegentlich als Text. Unlesbares bleibt unbekannt (`nil`), nie 0
/// (Review AN1-15).
struct LenientNumber: Decodable {
    let value: Double?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            value = number
        } else if let text = try? container.decode(String.self) {
            value = Double(text.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        } else {
            value = nil
        }
    }
}

/// Ein unlesbarer Teil der Antwort faellt einzeln weg, statt die ganze Antwort zu verwerfen.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) {
        value = try? Value(from: decoder)
    }
}
