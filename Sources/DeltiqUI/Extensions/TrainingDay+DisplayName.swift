#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import Foundation
import SwiftUI
import DeltiqCore
import DeltiqData

/// Lokalisierter Display-Name fuer SwiftData-`TrainingDay`.
///
/// Identisches Pattern wie `TrainingPlan.displayName`. Catalog-Lookup wenn
/// `localizationKey` gesetzt (geadoptete Template-Tage, und seit DEL-247
/// auch geadoptete "Plan bauen"-Tage), sonst Fallback auf `name`. Custom-Tage
/// und Legacy-Daten zeigen weiterhin ihre rohen (vermutlich deutschen)
/// Namen. Key-Aufloesung (inkl. der DEL-247-Zusammensetzung) via
/// `resolveDayLocalizationKey` in `DaySpec+DisplayName.swift`.
extension TrainingDay {
    public var displayName: String {
        if let custom = customName, !custom.isEmpty {
            return custom
        }
        if let key = localizationKey, !key.isEmpty {
            return resolveDayLocalizationKey(key)
        }
        return name
    }

    /// Titel des Tags in Plan, Editor und Dashboard. Der Verlauf nimmt `displayName`:
    /// dort stehen Trainings, kein Ruhetag.
    public var planTitle: String {
        RestDayTitle.replacesPlaceholder(
            type: type, name: name, customName: customName, localizationKey: localizationKey
        )
            ? resolveDayLocalizationKey("day.restDay.title")
            : displayName
    }

    /// Nur der lokalisierte System-Name (TextField-Placeholder).
    public var localizedSystemName: String {
        if let key = localizationKey, !key.isEmpty {
            return resolveDayLocalizationKey(key)
        }
        return name
    }
}
#endif
