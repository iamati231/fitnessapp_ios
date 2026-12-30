#if canImport(SwiftData)
import Foundation
import SwiftData

/// Zwei sichtbare Uebungen mit derselben Positionsnummer teilen sich im Workout eine Kennung, und "Uebung tauschen"
/// trifft dann die falsche.
extension TrainingDay {
    /// Nach dem Zurueckholen: `returning` (eben noch ausgeblendet) behaelt seine Nummer, die uebrigen weichen auf die
    /// naechsten freien. Ein Supersatz bleibt zusammen, auch wenn eine Zeile dafuer ihre Nummer abgibt; was nicht
    /// dazugehoert, rueckt hinter ihn.
    func shiftDuplicateOrderIndices(keeping returning: [Exercise]) {
        let rows = activeExercises
        func isReturning(_ row: Exercise) -> Bool { returning.contains { $0 === row } }
        var used = Set<Int>()
        Self.takeFreeOrderIndices(rows.filter(isReturning), used: &used)
        Self.takeFreeOrderIndices(rows.filter { !isReturning($0) }, used: &used)

        let sorted = rows.sorted { $0.orderIndex < $1.orderIndex }
        var ordered: [Exercise] = []
        for row in sorted where !ordered.contains(where: { $0 === row }) {
            guard let id = row.supersetId else { ordered.append(row); continue }
            // Vom ersten bis zum letzten Mitglied; der Ersatz eines Mitglieds zaehlt dazu.
            let members = sorted.indices.filter { sorted[$0].supersetId == id }
            ordered += sorted[members[0]...members[members.count - 1]].filter { Self.supersetOfSlot($0) == id }
        }
        var next = Int.min
        for row in ordered {
            if row.orderIndex < next { row.orderIndex = next }
            next = row.orderIndex + 1
        }
    }

    /// Supersatz eines Platzes. Ersatzzeilen ohne eigenen (aeltere Staende, Geraete-Anpassung) finden ihn beim
    /// Original dahinter. Die Kette ist begrenzt, damit ein Verweiskreis nicht haengt.
    private static func supersetOfSlot(_ row: Exercise) -> UUID? {
        sequence(first: row, next: { $0.swappedFromOriginal }).prefix(16).first { $0.supersetId != nil }?.supersetId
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
