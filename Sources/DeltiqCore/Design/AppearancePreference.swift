import Foundation

/// Die Einstellung „Darstellung“ (`pref_appearance`). Sie liegt in den Standard-Defaults der App; Widgets und
/// Live-Aktivitäten laufen in der Extension und lesen deshalb eine Kopie in der App-Gruppe.
public enum AppearancePreference: String, Sendable {
    case system, light, dark

    public static let defaultsKey = "pref_appearance"

    /// Unbekannte Werte gelten als „System“: Der Import schreibt jeden Text unter diesen Schlüssel.
    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .system
    }

    public static func read(from defaults: UserDefaults?) -> AppearancePreference {
        AppearancePreference(stored: defaults?.string(forKey: defaultsKey))
    }

    /// Kopiert die Wahl nach `group`. `true`, wenn sich dort etwas geändert hat.
    public static func mirror(from app: UserDefaults, to group: UserDefaults?) -> Bool {
        guard let group else { return false }
        let value = read(from: app)
        guard value != read(from: group) else { return false }
        group.set(value.rawValue, forKey: defaultsKey)
        return true
    }

    /// Home-Widgets: Erzwungen wird nur, wo iOS den eigenen Grund zeigt und die Farben nicht ersetzt. In StandBy
    /// und auf getöntem Home-Bildschirm nimmt iOS den Grund weg; dunkle Schrift stünde dann auf Schwarz.
    /// `nil`: wie das iPhone.
    public func forcedWidgetDark(showsBackground: Bool, isFullColor: Bool) -> Bool? {
        guard self != .system, showsBackground, isFullColor else { return nil }
        return self == .dark
    }

    /// Karte einer Live-Aktivität auf dem Sperrbildschirm. Gedimmt (Always-On) und im Standby bleibt sie dunkel.
    public func isActivityCardDark(systemIsDark: Bool, isDimmed: Bool, isFullScreen: Bool) -> Bool {
        if isDimmed || isFullScreen { return true }
        return self == .system ? systemIsDark : self == .dark
    }
}
