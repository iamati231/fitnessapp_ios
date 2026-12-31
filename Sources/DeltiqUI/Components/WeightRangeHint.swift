#if canImport(SwiftUI) && canImport(UIKit)
import Foundation
import DeltiqCore

extension WeightUnit {

    /// Hinweis zu den Grenzen der Gewichtsfelder (`BodyCalculations.plausibleWeightKg`), in dieser Einheit.
    var weightRangeHint: String {
        let range = BodyCalculations.plausibleWeightKg
        return String(format: String(localized: "measurement.validation.weightRange", bundle: .module),
                      Int(fromKg(range.lowerBound).rounded(.up)),
                      Int(fromKg(range.upperBound).rounded(.down)),
                      weightLabel)
    }

    /// Platzhalter der Rechner-Gewichtsfelder: das Zielgewicht als Beispiel, sonst 80 kg - nie als eingetragener Wert.
    func weightPlaceholder(goalWeightKg: Double?) -> String {
        let example = goalWeightKg.flatMap { BodyCalculations.plausibleWeightKg.contains($0) ? $0 : nil } ?? 80
        return String(format: String(localized: "calc.tdee.weightPlaceholder", bundle: .module),
                      "\(Int(fromKgForInput(example)))")
    }
}
#endif
