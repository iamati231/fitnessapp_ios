#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Issue 336: Wie haengt eine gespeicherte Plan-Zeile (`Exercise`) am Katalog? Die stabile Vorlage
/// (`exerciseTemplateID` -> `ExerciseTemplate.localizationKey` -> Slug) geht vor dem Namen; der Name
/// (inkl. alter deutscher Namen) entscheidet nur bei Zeilen ohne Vorlagen-ID.
enum PlanRowCatalogIdentity: Equatable {
    /// Eigene Uebung — die Vorlage existiert und ist `isCustom`. Eine Zeile, deren Vorlage
    /// komplett geloescht wurde, faellt NICHT mehr hierher, sondern auf den Namens-Lookup zurueck
    /// (siehe `catalogIdentity(in:)`) — nur eine echte, noch existierende Custom-Vorlage zaehlt als eigene.
    case custom
    /// Katalog-Uebung; `slug == nil`, wenn der Katalogeintrag nicht auffindbar ist.
    case catalog(slug: ExerciseSlug?)

    /// Kanonischer Katalogname: Eine Zeile mit altem Namen blockiert so auch den Ersatz, der denselben Eintrag meint.
    var catalogName: String? {
        guard case .catalog(let slug?) = self else { return nil }
        return ExerciseLibraryData.bySlug[slug]?.name
    }
}

extension Exercise {
    /// `context` nur noetig, wenn die Zeile noch in keinem Kontext liegt.
    func catalogIdentity(in context: ModelContext? = nil) -> PlanRowCatalogIdentity {
        if let templateID = exerciseTemplateID,
           let ctx = context ?? modelContext,
           let template = try? ctx.fetch(FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { t in t.id == templateID })).first {
            guard !template.isCustom else { return .custom }
            return .catalog(slug: template.catalogSlug ?? ExerciseLibraryData.byName[name]?.slug)
        }
        // Keine Vorlagen-ID, ODER eine gesetzte ID, deren Vorlage nicht mehr
        // existiert (z.B. von `LibrarySeeder.deduplicateTemplatesIfNeeded`
        // geloescht, ohne dass der einmalige `ExerciseTemplateIDBackfill` seither
        // erneut lief) — in beiden Faellen entscheidet derselbe alias-faehige
        // Namens-Lookup. Eine ECHTE eigene Uebung bleibt davon unberuehrt: deren
        // Vorlage existiert ja noch und wird oben bereits als `.custom` erkannt
        // (siehe `testCustomRowWithACatalogNameStaysCustom`) — nur eine tote ID
        // faellt jetzt nicht mehr pauschal auf `.custom` zurueck, obwohl der
        // Name einen Katalogeintrag eindeutig identifiziert.
        guard let spec = ExerciseLibraryData.byName[name] else { return .custom }
        return .catalog(slug: spec.slug)
    }
}

extension ExerciseTemplate {
    /// Slug des Katalogeintrags dieser Vorlage: zuerst der gespeicherte Key, sonst (aeltere Installationen) der Name.
    var catalogSlug: ExerciseSlug? {
        if let key = localizationKey {
            let slug = ExerciseTemplateSpec.slug(forLocalizationKey: key)
            if ExerciseLibraryData.bySlug[slug] != nil { return slug }
        }
        return ExerciseLibraryData.byName[name]?.slug
    }
}
#endif
