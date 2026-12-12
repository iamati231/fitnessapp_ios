import Foundation

/// Berechnet die Anzahl der Uebungsplaetze pro Krafttag, die zuerst an Muskeln der Fokusregion gehen.
enum FocusQuota {

    /// - Returns: Anzahl der Fokus-Slots fuer diesen Tag. 0 bei balanced oder neutralen Tagen.
    static func focusSlots(exerciseCount n: Int, dayType: DayType, daysPerWeek: Int, focus: TrainingFocus) -> Int {
        guard focus != .balanced else { return 0 }
        let kind = DayKind.classify(dayType, focus: focus)
        let raw: Int
        switch kind {
        case .neutral:
            return 0
        case .fullBody:
            raw = focus == .lowerBody ? iceil(0.5 * Double(n)) : iceil(0.6 * Double(n))
        case .focusDay:
            raw = iceil(0.83 * Double(n))
        case .counterDay:
            if focus == .lowerBody {
                raw = n >= 5 ? 2 : 1
            } else {
                // upperBody: 3 bei 4 Tagen und n>=6; sonst 2 bei n>=5; sonst 1
                raw = (daysPerWeek == 4 && n >= 6) ? 3 : (n >= 5 ? 2 : 1)
            }
        }
        return min(raw, n)
    }

    /// True fuer Fokus- und Ganzkörpertage (Fokus-Durchgang geht zuerst).
    /// False fuer Gegentage (regulaerer Durchgang zuerst — Tagesname unveraendert).
    static func isFocusFirstDay(_ dayType: DayType, focus: TrainingFocus) -> Bool {
        guard focus != .balanced else { return false }
        switch dayType {
        case .rest, .custom, .cardio: return false
        case .fullBody: return true
        case .legs, .lower: return focus == .lowerBody
        case .push, .pull, .upper, .chest, .back, .shoulders, .arms: return focus == .upperBody
        }
    }

    private static func iceil(_ x: Double) -> Int { Int(ceil(x)) }
}

// Interne Klassifikation eines DayType relativ zum gewaelten Schwerpunkt.
private enum DayKind {
    case fullBody, focusDay, counterDay, neutral

    static func classify(_ dayType: DayType, focus: TrainingFocus) -> DayKind {
        switch dayType {
        case .rest, .custom, .cardio:
            return .neutral
        case .fullBody:
            return .fullBody
        case .legs, .lower:
            return focus == .lowerBody ? .focusDay : .counterDay
        case .push, .pull, .upper, .chest, .back, .shoulders, .arms:
            return focus == .upperBody ? .focusDay : .counterDay
        }
    }
}
