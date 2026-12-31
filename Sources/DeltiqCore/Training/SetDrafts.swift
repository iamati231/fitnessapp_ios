/// Getippte, noch nicht abgehakte Werte je Satz (`SetRow`). Nur im Speicher, solange die App laeuft: "Zurueck" und
/// "Fortsetzen" oder ein geloeschter Nachbarsatz bauen die Zeilen neu, ohne diese Werte zu verlieren.
public struct SetDrafts<ID: Hashable> {
    public struct Values: Equatable {
        public var weight: Double?
        public var reps: Int
        public var rir: Float
        public var distanceText: String
        public var durationText: String

        public init(weight: Double?, reps: Int, rir: Float, distanceText: String, durationText: String) {
            self.weight = weight
            self.reps = reps
            self.rir = rir
            self.distanceText = distanceText
            self.durationText = durationText
        }
    }

    private struct Key: Hashable {
        let session: ID
        let exercise: ID
        let set: Int
    }

    private var entries: [Key: Values] = [:]

    public init() {}

    public func values(session: ID, exercise: ID, set: Int) -> Values? {
        entries[Key(session: session, exercise: exercise, set: set)]
    }

    /// `nil` vergisst den Entwurf.
    public mutating func keep(_ values: Values?, session: ID, exercise: ID, set: Int) {
        entries[Key(session: session, exercise: exercise, set: set)] = values
    }

    /// Satz `removed` entfaellt: die Entwuerfe dahinter ruecken wie die geloggten Saetze auf.
    public mutating func removeSet(_ removed: Int, session: ID, exercise: ID) {
        let affected = entries.filter { key, _ in
            key.session == session && key.exercise == exercise && key.set >= removed
        }
        for key in affected.keys {
            entries[key] = nil
        }
        for (key, values) in affected where key.set > removed {
            entries[Key(session: session, exercise: exercise, set: SetSlots.index(key.set, afterRemoving: removed))] = values
        }
    }
}
