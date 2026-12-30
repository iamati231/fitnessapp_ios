#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

extension Exercise {
    /// Basis einer Reduktion: der Vorschlag, sonst das zuletzt gehobene Gewicht (Review GE2-01 - der
    /// Plan-Assistent schreibt keinen Vorschlag, und ohne ihn tat der Deload-Knopf nichts).
    var reductionBase: Double? {
        // Die Historie nur lesen, wenn der Vorschlag fehlt: `AbsenceDeload.preview` laeuft beim Rendern.
        if let stored = suggestedWeight, stored > 0 { return stored }
        return ProgressionEvaluator.latestLiftedWeight(logs.compactMap { log -> (session: Date, weight: Double)? in
            guard let session = log.session, session.isCompleted, !session.isRestDay else { return nil }
            return (session: session.endTime, weight: log.weight)
        })
    }
}

/// Ein-Tap-Deload-Woche.
///
/// Macht aus der DEL-196-Empfehlung eine Handlung: `startDeload` halbiert
/// die Arbeitsgewichte aller Strength-Übungen des aktiven Plans und sichert
/// die Originale in `Exercise.deloadOriginalWeight`. `endDeload` stellt sie
/// wieder her — manuell per Button oder automatisch nach Ablauf (das
/// Ablaufdatum verwaltet die UI via `@AppStorage("deload_until")`).
///
/// **Was reduziert wird:** nur Working-Sets mit Vorschlag oder geloggtem
/// Gewicht (`Exercise.reductionBase`), kein Cardio, kein Time-Based, keine Warmup-/Cooldown-Übungen, keine
/// archivierten Snapshots. Übungen, die bereits einen Deload-Snapshot
/// tragen, werden übersprungen (doppeltes `startDeload` ist idempotent —
/// sonst würde ein zweiter Tap die Gewichte auf 25% drücken).
///
/// **Rundung:** auf 2,5 kg (kleinstes Plate-Paar), Minimum 20 kg (leere
/// Stange) — ein 30-kg-Curl-Deload auf 15 kg ist okay, aber Barbell-Lifts
/// unter Stangengewicht sind sinnlos. Wir runden simpel und lassen das
/// Minimum bei 2,5, weil wir hier nicht wissen, ob Barbell oder Kurzhantel.
@MainActor
public enum DeloadManager {

    /// Standard-Reduktion: 50% — gaengige Praxis-Faustregel (40-60% Last bei gleichbleibender Bewegung), eine
    /// Produktentscheidung; die Quellen in `docs/TRAININGSPLANUNG_EVIDENZ.md` belegen keinen bestimmten Deload-Faktor.
    public static let defaultFactor: Double = 0.5

    public static let defaultDurationDays: Int = 7

    /// Laeuft gerade ein Deload — aus Sicht der DATEN, nicht des
    /// Timers?
    ///
    /// Bisher war `@AppStorage("deload_until")` in der DashboardView die
    /// einzige Wahrheit darueber. Das hat zwei Loecher: der Key ist nicht
    /// portabel (Neuinstallation, Restore aus Backup) und er lebt in einer
    /// View, die andere Startpfade nicht kennt. Geht er verloren, bleiben die
    /// Gewichte reduziert, das Banner verschwindet — und damit der einzige
    /// UI-Pfad zu `endDeload`. Diese Nutzer sitzen dauerhaft auf halbierten
    /// Gewichten fest.
    ///
    /// `deloadOriginalWeight != nil` ist dagegen die belastbare Wahrheit: es
    /// wandert im Backup mit und ist genau dann gesetzt, wenn ein Original
    /// gesichert wurde und darauf wartet, zurueckgestellt zu werden.
    public static func isActive(in context: ModelContext) -> Bool {
        pendingCount(in: context) > 0
    }

    /// Wie viele Uebungen warten auf ihre Original-Gewichte? Fuer die
    /// Beschriftung des Beenden-Buttons ("N Uebungen").
    public static func pendingCount(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<Exercise>(
            predicate: #Predicate { $0.deloadOriginalWeight != nil }
        )
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// Reduziert die Gewichte des aktiven Plans. Liefert die Anzahl der
    /// angepassten Übungen (0 = es gab nichts zu reduzieren — UI sollte
    /// dann gar nicht erst in den Deload-Zustand wechseln).
    @discardableResult
    public static func startDeload(
        in context: ModelContext,
        factor: Double = defaultFactor
    ) throws -> Int {
        // Spiegelt den Guard aus `AbsenceDeload.apply` — kein stilles Erhoehen
        // von Gewichten bei factor >= 1, kein NaN/Inf.
        guard factor.isFinite, factor > 0, factor < 1.0 else { return 0 }
        let plans = try context.fetch(
            FetchDescriptor<TrainingPlan>(predicate: #Predicate { $0.isActive == true })
        )
        var changed: [(exercise: Exercise, original: Double?)] = []
        for plan in plans {
            for day in plan.days {
                for exercise in day.activeExercises {
                    guard !exercise.isCardio,
                          !exercise.isTimeBased,
                          exercise.role == .workingSet,
                          exercise.deloadOriginalWeight == nil,
                          let original = exercise.reductionBase else { continue }
                    let reduced = max((original * factor / 2.5).rounded() * 2.5, 2.5)
                    // Eine Reduktion erhoeht nie: bei Gewichten bis 2,5 kg (kleinster Plattensprung) gibt es nichts
                    // Niedrigeres - die Uebung bleibt unberuehrt und bekommt keinen Snapshot. Vorher machte das
                    // Minimum 2,5 aus 2,0 kg ein "reduziertes" Gewicht von 2,5 kg.
                    guard reduced < original else { continue }
                    changed.append((exercise, exercise.suggestedWeight))
                    exercise.deloadOriginalWeight = original
                    exercise.suggestedWeight = reduced
                }
            }
        }
        guard !changed.isEmpty else { return 0 }
        do {
            try context.save()
        } catch {
            // Ohne Rollback blieben die obigen Mutationen live im
            // ModelContext und koennten spaeter durch einen unabhaengigen Autosave
            // trotzdem landen - ohne das zugehoerige Timer-Update beim Caller.
            for change in changed {
                change.exercise.deloadOriginalWeight = nil
                change.exercise.suggestedWeight = change.original
            }
            throw error
        }
        return changed.count
    }

    /// Stellt alle Deload-Snapshots wieder her (planübergreifend — falls
    /// der User mitten im Deload den Plan gewechselt hat, sollen die alten
    /// Übungen trotzdem ihre Originale zurückbekommen). Liefert die Anzahl
    /// der restaurierten Übungen.
    @discardableResult
    public static func endDeload(in context: ModelContext) throws -> Int {
        let pending = try context.fetch(
            FetchDescriptor<Exercise>(predicate: #Predicate { $0.deloadOriginalWeight != nil })
        )
        guard !pending.isEmpty else { return 0 }
        let originals = pending.map {
            (exercise: $0, suggestedWeight: $0.suggestedWeight, deloadOriginalWeight: $0.deloadOriginalWeight,
             deloadRestoredAt: $0.deloadRestoredAt)
        }
        // Ohne den Zeitpunkt fuellte der naechste Satz weiter mit dem Deload-Gewicht vor (`SetWeightPrefill`).
        let restoredAt = Date()
        for exercise in pending {
            exercise.suggestedWeight = exercise.deloadOriginalWeight
            exercise.deloadOriginalWeight = nil
            exercise.deloadRestoredAt = restoredAt
        }
        do {
            try context.save()
        } catch {
            // Wie in `startDeload` - sonst bleiben die
            // zurueckgestellten Gewichte live im ModelContext, obwohl der Caller
            // nie von einem erfolgreichen `endDeload` erfahren hat.
            for original in originals {
                original.exercise.suggestedWeight = original.suggestedWeight
                original.exercise.deloadOriginalWeight = original.deloadOriginalWeight
                original.exercise.deloadRestoredAt = original.deloadRestoredAt
            }
            throw error
        }
        return pending.count
    }
}
#endif
