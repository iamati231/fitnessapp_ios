#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Persistierter Mahlzeitenplan für einen Tag.
/// Manuell angepasste Pläne (`isManuallyAdjusted == true`) dürfen vom Generator
/// nicht überschrieben werden — `fetchOrCreate` und `upsertGenerated` durchsetzen das.
@Model
public final class DailyMealPlan {
    /// Tagesbeginn in der Zeitzone, in der der Plan angelegt wurde; den Kalendertag
    /// liest `PlanDay`. Kein Uniqueness-Constraint (SwiftData hat keinen) —
    /// `fetchOrCreate` stellt sicher, dass pro Tag nur ein Plan gespeichert wird.
    public var date: Date

    @Relationship(deleteRule: .cascade, inverse: \PlannedMealAssignment.plan)
    public var assignments: [PlannedMealAssignment] = []

    /// Generatorwarnung bei unzureichender Rezeptauswahl. Nil = Plan ohne Einschränkung.
    public var generatorWarning: String?

    /// `true` wenn der Nutzer den Plan manuell angepasst hat.
    /// Generierte Pläne starten mit `false`. Beim Speichern einer manuellen Änderung
    /// muss der Caller dieses Flag setzen. `upsertGenerated` überschreibt solche Pläne nie.
    public var isManuallyAdjusted: Bool = false

    public init(date: Date, generatorWarning: String? = nil) {
        self.date = Calendar.current.startOfDay(for: date)
        self.generatorWarning = generatorWarning
    }

    /// Der Plan für den Tag von `day` aus `plans`, auch wenn er in einer anderen
    /// Zeitzone angelegt wurde. Alle Suchen nach einem Tag laufen hierüber.
    public static func plan(on day: Date, in plans: [DailyMealPlan]) -> DailyMealPlan? {
        PlanDay.plan(on: day, in: plans, date: { $0.date }, isEmpty: { $0.assignments.isEmpty })
    }

    /// Holt einen vorhandenen Plan für `date` oder legt einen neuen an.
    /// Normalisiert auf Tagesbeginn (startOfDay) — verhindert Duplikate durch
    /// unterschiedliche Uhrzeiten desselben Tages.
    @discardableResult
    public static func fetchOrCreate(
        for date: Date,
        in context: ModelContext
    ) throws -> DailyMealPlan {
        let start = Calendar.current.startOfDay(for: date)
        // Anderswo angelegte Pläne desselben Tages liegen bis zu 25 h daneben.
        let earliest = start.addingTimeInterval(-36 * 3600)
        let latest = start.addingTimeInterval(36 * 3600)
        let nearby = try context.fetch(FetchDescriptor<DailyMealPlan>(
            predicate: #Predicate { $0.date >= earliest && $0.date <= latest }
        ))
        if let existing = Self.plan(on: start, in: nearby) { return existing }
        let plan = DailyMealPlan(date: start)
        context.insert(plan)
        return plan
    }

    /// Speichert einen generierten Plan — überschreibt jedoch NIE einen manuell
    /// angepassten Plan. Gibt `true` zurück wenn der Plan tatsächlich aktualisiert wurde.
    @discardableResult
    public static func upsertGenerated(
        date: Date,
        assignments newAssignments: [PlannedMealAssignment],
        warning: String?,
        in context: ModelContext
    ) throws -> Bool {
        let plan = try fetchOrCreate(for: date, in: context)
        // Empty plan has nothing to protect — reset so generator can fill it.
        if plan.assignments.isEmpty { plan.isManuallyAdjusted = false }
        guard !plan.isManuallyAdjusted else {
            // Caller inserted newAssignments into context already
            // (so they can set `.plan` on success) - on rejection they'd otherwise
            // leak as orphaned, never-attached rows.
            newAssignments.forEach { context.delete($0) }
            return false
        }
        plan.assignments.forEach { context.delete($0) }
        plan.assignments = newAssignments
        plan.generatorWarning = warning
        return true
    }
}
#endif
