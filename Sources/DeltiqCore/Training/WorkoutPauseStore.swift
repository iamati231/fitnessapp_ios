import Foundation

/// Pausenstand laufender Zeit-Trainings. Er lebte nur als `@State` im Player und ging mit ihm
/// verloren (Player neu geoeffnet, App beendet). Schluessel ist die Startsekunde des Trainings:
/// nach dem Vorlauf steht sie fest, und vorher laesst sich nicht pausieren.
public enum WorkoutPauseStore {
    public static let defaultsKey = "workout_pause_states"

    public struct Pause: Codable, Equatable, Sendable {
        /// Summe aller beendeten Pausen.
        public var offset: TimeInterval
        /// Beginn der laufenden Pause, falls gerade pausiert ist.
        public var since: Date?

        public init(offset: TimeInterval = 0, since: Date? = nil) {
            self.offset = offset
            self.since = since
        }

        /// Alle Pausen bis `now`, die laufende eingeschlossen.
        public func total(now: Date = Date()) -> TimeInterval {
            offset + (since.map { max(0, now.timeIntervalSince($0)) } ?? 0)
        }

        /// Trainingssekunden seit `start`; waehrend einer Pause steht der Wert.
        public func elapsedSeconds(since start: Date, now: Date = Date()) -> Int {
            max(0, Int((since ?? now).timeIntervalSince(start) - offset))
        }
    }

    public static func load(sessionStart: Date, from defaults: UserDefaults = .standard) -> Pause {
        all(defaults)[key(sessionStart)] ?? Pause()
    }

    public static func save(_ pause: Pause, sessionStart: Date, to defaults: UserDefaults = .standard) {
        var states = all(defaults)
        states[key(sessionStart)] = pause
        write(states, to: defaults)
    }

    public static func clear(sessionStart: Date, in defaults: UserDefaults = .standard) {
        var states = all(defaults)
        states[key(sessionStart)] = nil
        write(states, to: defaults)
    }

    /// Entfernt alles ausser den offenen Trainings (verworfene oder anderswo beendete).
    public static func prune(keeping starts: [Date], in defaults: UserDefaults = .standard) {
        let open = Set(starts.map { key($0) })
        write(all(defaults).filter { open.contains($0.key) }, to: defaults)
    }

    private static func key(_ start: Date) -> String {
        String(Int(start.timeIntervalSince1970))
    }

    private static func all(_ defaults: UserDefaults) -> [String: Pause] {
        defaults.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode([String: Pause].self, from: $0) } ?? [:]
    }

    private static func write(_ states: [String: Pause], to defaults: UserDefaults) {
        if states.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(try? JSONEncoder().encode(states), forKey: defaultsKey)
        }
    }
}
