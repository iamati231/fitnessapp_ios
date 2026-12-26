#if canImport(SwiftData)
import Foundation
import SwiftData

/// Zwei sichtbare Uebungen mit derselben Positionsnummer teilen sich im Workout eine Kennung, und "Uebung tauschen"
/// trifft dann die falsche.
extension TrainingDay {
    /// Sichtbare Zeilen, die zwischen zwei Partnern eines Supersatzes stehen, ohne dazuzugehoeren.
    var rowsBetweenSupersetPartners: [(ObjectIdentifier, UUID)] {
        let sorted = activeExercises.sorted { ($0.orderIndex, $0.name) < ($1.orderIndex, $1.name) }
        return sorted.indices.compactMap { index in
            let after = sorted[(index + 1)...]
            guard sorted[index].supersetId == nil,
                  let id = sorted[..<index].reversed().compactMap(\.supersetId)
                      .first(where: { id in after.contains { $0.supersetId == id } }) else { return nil }
            return (ObjectIdentifier(sorted[index]), id)
        }
    }

    /// Nach dem Zurueckholen: `returning` (eben noch ausgeblendet) behaelt seine Nummer, die uebrigen weichen auf die
    /// naechsten freien. Ein Supersatz bleibt zusammen, auch wenn eine Zeile dafuer ihre Nummer abgibt; in ihm bleibt
    /// nur, was nach `between` schon vorher zwischen den Partnern stand.
    func shiftDuplicateOrderIndices(keeping returning: [Exercise], between: [ObjectIdentifier: UUID]) {
        let rows = activeExercises
        func isReturning(_ row: Exercise) -> Bool { returning.contains { $0 === row } }
        var used = Set<Int>()
        Self.takeFreeOrderIndices(rows.filter(isReturning), used: &used)
        Self.takeFreeOrderIndices(rows.filter { !isReturning($0) }, used: &used)

        let sorted = rows.sorted { $0.orderIndex < $1.orderIndex }
        var ordered: [Exercise] = []
        for row in sorted where !ordered.contains(where: { $0 === row }) {
            guard let id = row.supersetId else { ordered.append(row); continue }
            // Vom ersten bis zum letzten Mitglied.
            let members = sorted.indices.filter { sorted[$0].supersetId == id }
            ordered += sorted[members[0]...members[members.count - 1]].filter {
                $0.supersetId == id || ($0.supersetId == nil && between[ObjectIdentifier($0)] == id)
            }
        }
        var next = Int.min
        for row in ordered {
            if row.orderIndex < next { row.orderIndex = next }
            next = row.orderIndex + 1
        }
    }

    /// Positionsnummer je sichtbarer Uebung, der Ausgangsstand fuer "Verwerfen".
    public var activeOrderIndices: [PersistentIdentifier: Int] {
        Dictionary(uniqueKeysWithValues: activeExercises.map { ($0.persistentModelID, $0.orderIndex) })
    }

    /// "Verwerfen": die Zeilen aus `snapshot` bekommen ihre Nummer zurueck. Seither dazugekommene oder
    /// zurueckgeholte behalten ihre, ausser sie ist jetzt belegt: dann nehmen sie die naechste freie.
    public func restoreOrderIndices(_ snapshot: [PersistentIdentifier: Int]) {
        var used = Set<Int>()
        var others: [Exercise] = []
        for exercise in activeExercises {
            if let original = snapshot[exercise.persistentModelID] {
                exercise.orderIndex = original
                used.insert(original)
            } else {
                others.append(exercise)
            }
        }
        Self.takeFreeOrderIndices(others, used: &used)
    }

    /// Kleinere Nummern zuerst: jede Zeile behaelt ihre, wenn sie frei ist, sonst nimmt sie die naechste freie.
    private static func takeFreeOrderIndices(_ rows: [Exercise], used: inout Set<Int>) {
        for row in rows.sorted(by: { ($0.orderIndex, $0.name) < ($1.orderIndex, $1.name) }) {
            while used.contains(row.orderIndex) { row.orderIndex += 1 }
            used.insert(row.orderIndex)
        }
    }
}
#endif
