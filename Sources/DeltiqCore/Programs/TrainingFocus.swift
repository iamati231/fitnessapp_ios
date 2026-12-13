import Foundation

/// Trainings-Schwerpunkt des Nutzers (S1-Entscheidung 2026-12-12).
/// Einzige Stelle in Programs, die `BodyFormulaProfile` liest.
public enum TrainingFocus: String, Codable, Sendable, CaseIterable, Hashable {
    case balanced
    case lowerBody
    case upperBody

    /// Vorschlag auf Basis des Geschlechts; der Nutzer kann ihn ueberschreiben.
    public static func suggested(for sex: BodyFormulaProfile) -> TrainingFocus {
        switch sex {
        case .female: return .lowerBody
        case .male:   return .upperBody
        }
    }

    /// `nil` bei `balanced` (kein Regions-Fokus).
    public var region: MuscleRegion? {
        switch self {
        case .balanced:  return nil
        case .lowerBody: return .lower
        case .upperBody: return .upper
        }
    }

    /// Priorisierte Muskeln fuer das Rebalancing (Phase C). Leer bei `balanced`.
    public var focusMuscles: [MuscleGroup] {
        switch self {
        case .balanced:  return []
        case .lowerBody: return [.glutes, .hamstrings, .quads]
        case .upperBody: return [.shoulders, .back, .chest]
        }
    }

    public var localizedNameKey: String { "training.focus.\(rawValue).label" }
    public var localizedBlurbKey: String { "training.focus.\(rawValue).blurb" }
}
