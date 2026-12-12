#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Issue 336: Wie haengt eine gespeicherte Plan-Zeile (`Exercise`) am Katalog? Die stabile Vorlage
/// (`exerciseTemplateID` -> `ExerciseTemplate.localizationKey` -> Slug) geht vor dem Namen; der Name
/// (inkl. alter deutscher Namen) entscheidet nur bei Zeilen ohne Vorlagen-ID.
enum PlanRowCatalogIdentity: Equatable {
    /// Eigene Uebung. Auch eine Zeile, deren Vorlage geloescht wurde, zaehlt defensiv als eigene.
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
        if let templateID = exerciseTemplateID {
            guard let ctx = context ?? modelContext,
                  let template = try? ctx.fetch(FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { t in t.id == templateID })).first,
                  !template.isCustom
            else { return .custom }
            return .catalog(slug: template.catalogSlug ?? ExerciseLibraryData.byName[name]?.slug)
        }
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
