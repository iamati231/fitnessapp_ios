import Foundation

/// Welche Linie im Cardio-Pace-Chart ein Log fuellt: die Uebung, wie der Nutzer
/// sie sieht (Name und Equipment). Die Vorlagen-ID entscheidet nur ueber den
/// Namen — eine umbenannte Uebung laeuft unter ihrem neuesten Namen weiter.
///
/// Bewusst nicht „ID zuerst": nachgetragene, importierte und aus Plaenen
/// erzeugte Logs tragen keine ID. Sie bildeten eine zweite Gruppe mit derselben
/// Beschriftung, und ein einzelner Lauf darin war im Chart nicht zu sehen.
public struct CardioLineKey: Hashable, Sendable {
    public let name: String
    public let equipment: CardioEquipment

    /// Ein Key je Log, in der Reihenfolge der Eingabe.
    public static func keys(
        for logs: [(templateID: UUID?, name: String, equipment: CardioEquipment, date: Date)]
    ) -> [CardioLineKey] {
        var newest: [UUID: (name: String, date: Date)] = [:]
        for log in logs {
            guard let id = log.templateID else { continue }
            if let known = newest[id], known.date >= log.date { continue }
            newest[id] = (log.name, log.date)
        }
        return logs.map { log in
            CardioLineKey(name: log.templateID.flatMap { newest[$0]?.name } ?? log.name,
                          equipment: log.equipment)
        }
    }
}

extension CardioEquipment {
    /// Das Geraet, nach dem Chart und Rekorde trennen: auf der Uebung "Laufband" zaehlt ein Lauf auch ohne
    /// gewaehltes Geraet als Laufband.
    public func effective(forExerciseNamed name: String?) -> CardioEquipment {
        guard self == .none, let name, HealthWorkoutPlanner.isTreadmill(exerciseName: name) else { return self }
        return .treadmill
    }

    /// Ob das Geraet neben dem Uebungsnamen stehen soll ("Laufband · Laufband" sagt nichts).
    public func addsInformation(toExerciseNamed name: String) -> Bool {
        self != .none && !(self == .treadmill && HealthWorkoutPlanner.isTreadmill(exerciseName: name))
    }
}
