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
        return localizedSystemName
    }

    /// Nur der lokalisierte System-Name (TextField-Placeholder).
    public var localizedSystemName: String {
        // Audit S7-02: ein zum Trainingstag gemachter Ruhetag behaelt den Ruhetag-Namen nicht.
        let hasRestName = localizationKey == "day.restDay.title"
            || ((localizationKey ?? "").isEmpty && name == "Ruhetag")
        if type != .rest, hasRestName {
            return String(localized: type.localizedName)
        }
        if let key = localizationKey, !key.isEmpty {
            return resolveDayLocalizationKey(key)
        }
        return name
    }
}
#endif
