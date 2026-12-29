import Foundation

/// Ausstattung eines Trainingsorts, so wie sie gespeichert ist.
public struct LocationEquipment: Sendable, Equatable {
    public var profile: UserEquipmentProfile
    public var confirmedComplete: Bool

    public init(profile: UserEquipmentProfile = UserEquipmentProfile(), confirmedComplete: Bool = false) {
        self.profile = profile
        self.confirmedComplete = confirmedComplete
    }

    /// Womit der Ausstattungs-Editor beim Wechsel auf einen Ort beginnt. `touched`: der Stand ist eine Angabe des
    /// Nutzers und wird beim Speichern als bestätigt geschrieben.
    public static func editorStart(
        at environment: EnvironmentType, stored: LocationEquipment?
    ) -> (equipment: UserEquipmentProfile, touched: Bool) {
        if let stored, stored.confirmedComplete { return (stored.profile, true) }
        let entered = stored?.profile ?? UserEquipmentProfile()
        switch environment {
        case .gym:
            // Die Standardannahme ist keine Aussage des Nutzers; seine Ausschlüsse gehen vor.
            return (EquipmentPlanningResolver.resolve(
                environment: .gym, individualProfile: entered, confirmedComplete: false
            ).effectiveProfile, false)
        case .homeGym:
            // Nichts angekreuzt, bis der Nutzer selbst etwas eingetragen hat.
            return (entered, false)
        case .noEquipment:
            var bodyweight = UserEquipmentProfile()
            bodyweight.confirmRemainingAsUnavailable()
            return (bodyweight, true)
        }
    }
}

/// Die Ausstattung der gerade nicht gewählten Trainingsorte als flache Einträge (`Ort|Zustand|Gerät`), so wie sie in
/// `UserBodyProfile.equipmentByLocationRaw` und in der Sicherung stehen. Für den gewählten Ort gelten die einzelnen
/// Ausstattungsfelder des Profils.
public struct StoredLocationEquipment: Sendable, Equatable {
    public private(set) var raw: [String]

    public init(raw: [String] = []) {
        self.raw = raw
    }

    /// `nil`, wenn zu diesem Ort nichts abgelegt ist. Unlesbare Einträge werden übersprungen.
    public subscript(environment: EnvironmentType) -> LocationEquipment? {
        var availability: [EquipmentItem: EquipmentAvailability] = [:]
        var counts: [EquipmentItem: Int] = [:]
        var confirmed = false
        for entry in raw {
            let parts = entry.split(separator: "|").map(String.init)
            guard parts.count == 3, parts[0] == environment.rawValue else { continue }
            if parts[1] == "confirmed" {
                confirmed = parts[2] == "true"
            } else if parts[1] == "count" {
                let pair = parts[2].split(separator: ":").map(String.init)
                guard pair.count == 2, let item = EquipmentItem(rawValue: pair[0]),
                      let count = Int(pair[1]), count >= 0 else { continue }
                counts[item] = count
            } else if let state = EquipmentAvailability(rawValue: parts[1]),
                      let item = EquipmentItem(rawValue: parts[2]) {
                availability[item] = state
            }
        }
        guard confirmed || !availability.isEmpty || !counts.isEmpty else { return nil }
        return LocationEquipment(
            profile: UserEquipmentProfile(availability: availability, counts: counts), confirmedComplete: confirmed)
    }

    public mutating func store(_ equipment: LocationEquipment, at environment: EnvironmentType) {
        let prefix = environment.rawValue + "|"
        var entries = raw.filter { !$0.hasPrefix(prefix) }
        entries += equipment.profile.availability.map { "\(prefix)\($0.value.rawValue)|\($0.key.rawValue)" }
        entries += equipment.profile.counts.map { "\(prefix)count|\($0.key.rawValue):\($0.value)" }
        if equipment.confirmedComplete { entries.append("\(prefix)confirmed|true") }
        raw = entries.sorted()
    }

    /// Die Listen aus `incoming` ersetzen die aus `stored`. Orte, die `incoming` nicht nennt, behalten ihre.
    public static func merged(_ stored: [String], with incoming: [String]) -> [String] {
        let location: (String) -> Substring = { $0.prefix { $0 != "|" } }
        let named = Set(incoming.map(location))
        return (stored.filter { !named.contains(location($0)) } + incoming).sorted()
    }

    /// Legt die Ausstattung des alten Orts ab und liefert die des neuen, ohne Ablage eine leere.
    public mutating func switchLocation(
        from old: EnvironmentType, to new: EnvironmentType, leaving: LocationEquipment
    ) -> LocationEquipment {
        store(leaving, at: old)
        return self[new] ?? LocationEquipment()
    }
}
