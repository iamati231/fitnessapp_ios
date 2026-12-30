/// Baseline fuer "Verwerfen" in Editoren, deren Unteransichten selbst speichern.
public enum DiscardBaseline {

    /// Uebernimmt in `baseline`, was sich zwischen dem Verlassen der Ansicht (`left`) und dem Zurueckkommen (`now`)
    /// geaendert hat. Was schon vorher offen war, bleibt verwerfbar.
    public static func absorbing<Key: Hashable, Value: Equatable>(
        _ baseline: [Key: Value], left: [Key: Value], now: [Key: Value]
    ) -> [Key: Value] {
        var result = baseline
        for (key, value) in now {
            guard let before = left[key], before != value, result[key] != nil else { continue }
            result[key] = value
        }
        return result
    }
}
