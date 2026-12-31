#if canImport(SwiftData)
import Foundation
import SwiftData

/// Loescht Plaene so, wie es die Plan-Liste braucht. Die Sperre bei laufendem Training prueft der Aufrufer.
///
/// Reihenfolge aus Geraeteabstuerzen (siehe Git-Historie `PlansListView`): den aktiven Plan vor jedem Speichern
/// deaktivieren (das Dashboard liest `activePlans.first` tief verschachtelt), dann die Tage loeschen und speichern, die
/// Plaene erst im zweiten Speichern. Kein `rollback()` - der Kontext ist geteilt.
@MainActor
public enum PlanDeletion {
    public static func delete(_ plans: [TrainingPlan], in context: ModelContext) throws {
        for plan in plans where plan.isActive { plan.isActive = false }
        for plan in plans {
            for day in plan.days { context.delete(day) }
        }
        try context.save()
        for plan in plans { context.delete(plan) }
        try context.save()
    }
}
#endif
