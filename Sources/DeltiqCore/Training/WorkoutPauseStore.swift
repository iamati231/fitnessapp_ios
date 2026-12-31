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
        pauses(defaults)[key(sessionStart)] ?? Pause()
    }

    public static func save(_ pause: Pause, sessionStart: Date, to defaults: UserDefaults = .standard) {
        var states = pauses(defaults)
        states[key(sessionStart)] = pause
        write(states, defaultsKey, to: defaults)
    }

    /// Minuten eines EMOM, die der Player selbst gesehen hat (Review TR1-03).
    public static let seenMinutesKey = "workout_seen_minutes"

    public static func seenMinutes(sessionStart: Date, from defaults: UserDefaults = .standard) -> Int {
        seen(defaults)[key(sessionStart)] ?? 0
    }

    /// Waechst nur: eine kleinere Angabe aendert nichts.
    public static func saveSeenMinutes(_ minutes: Int, sessionStart: Date, to defaults: UserDefaults = .standard) {
        var states = seen(defaults)
        guard minutes > states[key(sessionStart)] ?? 0 else { return }
        states[key(sessionStart)] = minutes
        write(states, seenMinutesKey, to: defaults)
    }

    public static func clear(sessionStart: Date, in defaults: UserDefaults = .standard) {
        var states = pauses(defaults)
        states[key(sessionStart)] = nil
        write(states, defaultsKey, to: defaults)
        var minutes = seen(defaults)
        minutes[key(sessionStart)] = nil
        write(minutes, seenMinutesKey, to: defaults)
    }

    /// Entfernt alles ausser den offenen Trainings (verworfene oder anderswo beendete).
    public static func prune(keeping starts: [Date], in defaults: UserDefaults = .standard) {
        let open = Set(starts.map { key($0) })
        write(pauses(defaults).filter { open.contains($0.key) }, defaultsKey, to: defaults)
        write(seen(defaults).filter { open.contains($0.key) }, seenMinutesKey, to: defaults)
    }

    private static func key(_ start: Date) -> String {
        String(Int(start.timeIntervalSince1970))
    }

    private static func pauses(_ defaults: UserDefaults) -> [String: Pause] {
        all(defaultsKey, defaults)
    }

    private static func seen(_ defaults: UserDefaults) -> [String: Int] {
        all(seenMinutesKey, defaults)
    }

    private static func all<Value: Decodable>(_ name: String, _ defaults: UserDefaults) -> [String: Value] {
        defaults.data(forKey: name)
            .flatMap { try? JSONDecoder().decode([String: Value].self, from: $0) } ?? [:]
    }

    private static func write<Value: Encodable>(_ states: [String: Value], _ name: String, to defaults: UserDefaults) {
        if states.isEmpty {
            defaults.removeObject(forKey: name)
        } else {
            defaults.set(try? JSONEncoder().encode(states), forKey: name)
        }
    }
}
