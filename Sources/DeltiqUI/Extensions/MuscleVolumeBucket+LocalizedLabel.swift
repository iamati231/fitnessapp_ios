#if canImport(SwiftUI) && canImport(UIKit)
import Foundation
import SwiftUI
import DeltiqCore

/// DEL-180: Lokalisiertes Bucket-Label fuer `MuscleVolumeBucket`. Core
/// (`MuscleVolumeBucket.label`) bleibt bewusst hartcodiert deutsch —
/// View-Layer ist der richtige Ort fuer i18n. Gemeinsam genutzt von
/// `DashboardView` (Muscle-Heatmap) und `MuscleGroupDetailView`.
extension MuscleVolumeBucket {
    public var localizedLabel: String {
        switch self {
        case .untrained:    return String(localized: "muscleVolume.bucket.untrained", bundle: .module)
        case .maintenance:  return String(localized: "muscleVolume.bucket.maintenance", bundle: .module)
        case .optimal:      return String(localized: "muscleVolume.bucket.optimal", bundle: .module)
        case .overreaching: return String(localized: "muscleVolume.bucket.overreaching", bundle: .module)
        }
    }
}
#endif
