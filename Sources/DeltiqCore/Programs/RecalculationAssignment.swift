import Foundation

/// „Neu rechnen“ mit trainierten oder geänderten Tagen: welcher Tag bekommt welche neu gerechnete Einheit?
/// Nicht nur die Stelle zählt - die neue Rechnung kann die Woche anders ordnen (`spreadByHardness`), dann stünde die
/// Einheit eines stehengelassenen Tages doppelt da und eine andere fehlte.
public enum RecalculationAssignment {

    public struct StoredDay: Sendable {
        public let sequenceIndex: Int
        public let isLocked: Bool
        public let isRecovery: Bool
        public let name: String
        public let type: DayType
        public let exerciseNames: Set<String>

        public init(
            sequenceIndex: Int, isLocked: Bool, isRecovery: Bool, name: String, type: DayType, exerciseNames: Set<String>
        ) {
            self.sequenceIndex = sequenceIndex
            self.isLocked = isLocked
            self.isRecovery = isRecovery
            self.name = name
            self.type = type
            self.exerciseNames = exerciseNames
        }
    }

    /// Je Eintrag in `stored` (gleiche Reihenfolge) die Einheit, die der Tag bekommt. `nil`: gesperrt, oder keine
    /// Einheit mehr uebrig. `previous` stammt aus dem gespeicherten Input, `next` aus dem neuen.
    public static func assign(
        _ stored: [StoredDay],
        previous: [PlanGenerator.Result.GeneratedDay],
        next: [PlanGenerator.Result.GeneratedDay]
    ) -> [DaySpec?] {
        // Wer haelt welche alte Einheit: gleiche Tag-Art vor anderer, dann die groesste Uebereinstimmung, jede nur einmal.
        // Freie Tage passen exakt (auch im Wizard verschobene), so bleibt fuer die gesperrten nur ihre eigene.
        let pairs = stored.indices.flatMap { day in
            previous.indices
                .filter { stored[day].isRecovery == ActiveRecoveryDay.isRecoveryDay(previous[$0].spec) }
                .map { (day: day, old: $0, score: score(stored[day], previous[$0].spec)) }
        }.sorted { $0.score > $1.score }
        var held = [Int?](repeating: nil, count: stored.count)
        var claimed = Set<Int>()
        for pair in pairs where held[pair.day] == nil && !claimed.contains(pair.old) {
            held[pair.day] = previous[pair.old].unitID
            claimed.insert(pair.old)
        }

        // Gesperrte Tage behalten ihre Einheit. Die uebrigen neuen fuellen die freien Tage in neuer Reihenfolge - ohne
        // die, deren Tag geloescht wurde.
        let locked = Set(stored.indices.filter { stored[$0].isLocked }.compactMap { held[$0] })
        let deleted = Set(previous.map(\.unitID)).subtracting(held.compactMap { $0 })
        var open = next.filter { !locked.contains($0.unitID) && !deleted.contains($0.unitID) }.map(\.spec)
        let free = stored.indices.filter { !stored[$0].isLocked }
            .sorted { stored[$0].sequenceIndex < stored[$1].sequenceIndex }
        var result = [DaySpec?](repeating: nil, count: stored.count)
        for day in free {
            guard let index = open.firstIndex(where: { ActiveRecoveryDay.isRecoveryDay($0) == stored[day].isRecovery })
            else { continue }
            result[day] = open.remove(at: index)
        }

        // Die neue Rechnung zaehlt ihre Titel nach Wochenstelle: ein freier Tag darf nicht wie ein stehengelassener heissen.
        let lockedTitles = Set(stored.filter(\.isLocked).map { bare($0.name) })
        var used = lockedTitles.union(free.compactMap { result[$0].map { bare($0.name) } })
        for day in free {
            guard let spec = result[day], lockedTitles.contains(bare(spec.name)) else { continue }
            let renamed = retitled(spec, avoiding: used)
            used.insert(bare(renamed.name))
            result[day] = renamed
        }
        return result
    }

    /// Titel ohne Geraete-Praefix („Langhantel · “): nach einem Wechsel traegt ihn oft nur noch der alte Tag.
    private static func bare(_ title: String) -> String {
        title.components(separatedBy: " · ").last ?? title
    }

    /// Erst die Tag-Art (in Plaenen aus einem aelteren Generator stehen andere Uebungen), dann der Anteil gleicher
    /// Uebungen, bei Gleichstand (auch ohne jede Uebereinstimmung) die Stelle.
    private static func score(_ day: StoredDay, _ spec: DaySpec) -> (Int, Double, Int) {
        let names = Set(spec.exercises.map(\.name))
        let union = day.exerciseNames.union(names).count
        let overlap = union == 0 ? 0 : Double(day.exerciseNames.intersection(names).count) / Double(union)
        return (day.type == spec.type ? 1 : 0, overlap, day.sequenceIndex == spec.sequenceIndex ? 1 : 0)
    }

    /// Naechster freier Buchstabe bzw. naechste freie Ganzkoerper-Nummer, Name und Key gekoppelt
    /// (Format wie in `PlanGenerator`).
    private static func retitled(_ spec: DaySpec, avoiding used: Set<String>) -> DaySpec {
        var stem = spec.name
        var keyStem = spec.localizationKey
        var isNumbered = false
        if let key = spec.localizationKey, let hash = key.lastIndex(of: "#") {
            let token = key[key.index(after: hash)...]
            if spec.name.hasSuffix(" \(token)") {
                stem = String(spec.name.dropLast(token.count + 1))
                keyStem = String(key[..<hash])
                isNumbered = token.allSatisfy(\.isNumber)
            }
        }
        let tokens = isNumbered ? (1...26).map(String.init) : "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
        guard let token = tokens.first(where: { !used.contains(bare("\(stem) \($0)")) }) else { return spec }
        return spec.renamed("\(stem) \(token)", localizationKey: keyStem.map { "\($0)#\(token)" })
    }
}
