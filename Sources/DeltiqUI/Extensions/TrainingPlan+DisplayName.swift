#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import Foundation
import SwiftUI
import DeltiqData

/// DEL-123: Lokalisierter Display-Name fuer SwiftData-`TrainingPlan`.
///
/// Vertrag analog zu `ProgramTemplate.displayName` aus DEL-115:
///   * Wenn `localizationKey` non-nil + non-empty (geadoptete Templates
///     ab DEL-123), wird der Catalog-Eintrag aufgeloest. Multilinguales
///     Rendering.
///   * Sonst Fallback auf rohes `name`-Feld. Das deckt:
///     - Custom-User-Plaene (kein Template-Origin)
///     - Legacy-Daten (Plaene adopted vor DEL-123) — die zeigen weiterhin
///       den deutschen Snapshot bis der User den Plan re-adopted ODER
///       wir einen Backfill-Pass implementieren (LibrarySeeder-style).
///   * User-Umbenennen schreibt `customName`, niemals `name` (siehe
///     `PlanEditorView`s Rename-Binding). `displayName` prueft `customName`
///     zuerst und gewinnt dann unconditional vor einem gesetzten
///     `localizationKey` (DEL-125) — das fruehere "Rename wird vom
///     Lookup-Wert ueberdeckt"-Problem ist dadurch bereits geloest, kein
///     offenes Ticket mehr.
extension TrainingPlan {
    public var displayName: String {
        // DEL-125: User-Custom-Override gewinnt.
        if let custom = customName, !custom.isEmpty {
            return custom
        }
        if let key = localizationKey, !key.isEmpty {
            return String(localized: String.LocalizationValue(key), bundle: .module)
        }
        return name
    }

    /// DEL-125: nur der lokalisierte System-Name (TextField-Placeholder).
    public var localizedSystemName: String {
        if let key = localizationKey, !key.isEmpty {
            return String(localized: String.LocalizationValue(key), bundle: .module)
        }
        return name
    }
}
#endif
