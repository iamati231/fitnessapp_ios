#if canImport(SwiftData)
import Foundation
import SwiftData

/// Nachtrag beim App-Start: `Exercise`-Zeilen aus Builds ohne `instanceID` bekommen eine. Ohne sie findet
/// `SessionContentResolver` sie in einem offenen Training nur über Vorlage, Platz und Name. Nach dem Löschen
/// einer Übung im Tag-Editor rücken die folgenden nach und sind dann nur noch lesbar (im Zeit- und
/// Zirkel-Player fehlen sie).
///
/// Einmalig über das Predicate, ohne `UserDefaults`-Flag: neue Zeilen tragen die Kennung ab `init`.
/// Snapshots bleiben unverändert, ein beim Update offenes Training löst weiter über den Rückfall auf.
public enum ExerciseInstanceIDBackfill {

    /// - Returns: Anzahl der nachgetragenen Zeilen.
    @MainActor
    @discardableResult
    public static func runIfNeeded(in context: ModelContext) -> Int {
        let missing = FetchDescriptor<Exercise>(predicate: #Predicate { $0.instanceID == nil })
        guard let rows = try? context.fetch(missing), !rows.isEmpty else { return 0 }
        for row in rows {
            row.instanceID = UUID()
        }
        try? context.save()
        return rows.count
    }
}
#endif
