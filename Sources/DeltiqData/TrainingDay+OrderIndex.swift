#if canImport(SwiftData)
import Foundation
import SwiftData

/// Zwei sichtbare Uebungen mit derselben Positionsnummer teilen sich im Workout eine Kennung, und "Uebung tauschen"
/// trifft dann die falsche.
extension TrainingDay {
    /// Nach dem Zurueckholen: `returning` (eben noch ausgeblendet) behaelt seine Nummer, die uebrigen weichen auf die
    /// naechsten freien. Ein Supersatz bleibt zusammen, auch wenn eine Zeile dafuer ihre Nummer abgibt; in ihm bleibt
    /// nur, was schon vorher zwischen den Partnern stand.
    func shiftDuplicateOrderIndices(keeping returning: [Exercise]) {
        let rows = activeExercises
        func isReturning(_ row: Exercise) -> Bool { returning.contains { $0 === row } }
        // Die Plaetze von vorher: ohne die eben eingeblendeten und vor dem Umnummerieren.
        let between = Self.rowsBetweenPartners(rows.filter { !isReturning($0) })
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
                (Self.supersetOfSlot($0) ?? between[ObjectIdentifier($0)]) == id
            }
        }
        var next = Int.min
        for row in ordered {
            if row.orderIndex < next { row.orderIndex = next }
            next = row.orderIndex + 1
        }
    }

    /// Supersatz eines Platzes. Ersatzzeilen tragen selbst keinen, er steht beim Original dahinter. Die Kette ist
    /// begrenzt, damit ein Verweiskreis nicht haengt.
    private static func supersetOfSlot(_ row: Exercise) -> UUID? {
        sequence(first: row, next: { $0.swappedFromOriginal }).prefix(16).first { $0.supersetId != nil }?.supersetId
    }

    /// Zeilen ohne Supersatz, die zwischen zwei Plaetzen desselben Supersatzes stehen.
    private static func rowsBetweenPartners(_ rows: [Exercise]) -> [ObjectIdentifier: UUID] {
        let sorted = rows.sorted { ($0.orderIndex, $0.name) < ($1.orderIndex, $1.name) }
        let slots = sorted.map(supersetOfSlot)
        var between: [ObjectIdentifier: UUID] = [:]
        for index in sorted.indices where slots[index] == nil {
            between[ObjectIdentifier(sorted[index])] = slots[..<index].reversed()
                .compactMap { $0 }.first { slots[(index + 1)...].contains($0) }
        }
        return between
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
