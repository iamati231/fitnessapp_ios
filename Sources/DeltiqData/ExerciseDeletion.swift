#if canImport(SwiftData)
import Foundation
import SwiftData

/// Loescht eine Uebung eines Plan-Tags, ohne Verweise ins Leere zu lassen.
public enum ExerciseDeletion {
    /// Nur `row` verschwindet. Die Uebung, die sie ersetzt hat, bleibt ausgeblendet und kommt beim Zurueckwechseln
    /// wieder (Review PL1-16). Andere Zeilen des Tages, die auf `row` zeigen ("nur dieses Training"), zeigen danach
    /// auf diese Uebung oder nirgends (Review PL2-20). Speichert nicht.
    public static func delete(_ row: Exercise, in context: ModelContext) {
        let rows = row.day?.exercises ?? []
        // Nur Zeilen, die es noch gibt: ein Verweis auf eine geloeschte Zeile bleibt stehen und darf nicht gelesen werden.
        func replaced(by exercise: Exercise) -> Exercise? {
            guard let id = exercise.swappedFromOriginal?.persistentModelID else { return nil }
            return rows.first { $0.persistentModelID == id && $0 !== exercise }
        }
        let previous = replaced(by: row)
        for other in rows where other !== row && other.swappedFromOriginal?.persistentModelID == row.persistentModelID {
            other.swappedFromOriginal = previous === other ? nil : previous
        }
        if let previous, previous.isArchived {
            previous.archivedByEnvironmentChange = true
            previous.orderIndex = row.orderIndex
            // Der Platz verlaesst seinen Supersatz, samt den Uebungen dahinter.
            var member: Exercise? = previous
            var seen: Set<PersistentIdentifier> = []
            while let current = member, seen.insert(current.persistentModelID).inserted {
                current.supersetId = nil
                member = replaced(by: current)
            }
        }
        context.delete(row)
    }
}
#endif
