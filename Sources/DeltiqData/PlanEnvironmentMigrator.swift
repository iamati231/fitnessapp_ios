#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Vorschau-Daten für einen einzelnen Plan vor einem Env-Swap oder -Restore.
/// Wird in der Preview-Sheet angezeigt, bevor irgendeine Mutation stattfindet.
public struct EnvSwapPlanPreview: Identifiable, Sendable {
    public struct Swap: Sendable {
        public let original: String
        public let replacement: String
    }
    public let id: UUID
    public let planName: String
    /// Für Swap: original→Ersatz. Für Restore: temp-Name→original-Name.
    public let swaps: [Swap]
    /// Übungen ohne kompatible Alternative — werden archiviert.
    public let archived: [String]
    /// Übungen, die beim Restore reaktiviert werden (archivedByEnvironmentChange).
    public let restored: [String]
    public var hasChanges: Bool { !swaps.isEmpty || !archived.isEmpty || !restored.isEmpty }

    public init(id: UUID = UUID(), planName: String, swaps: [Swap], archived: [String], restored: [String] = []) {
        self.id = id
        self.planName = planName
        self.swaps = swaps
        self.archived = archived
        self.restored = restored
    }
}

/// Result-Tuple eines Environment-Swap-Laufs. UI nutzt die drei Zahlen fuer den
/// Toast/Confirmation-Output ("3 ersetzt · 1 ohne Alternative · 2 unveraendert").
public struct PlanEnvironmentSwapResult: Equatable, Sendable {
    public let swapped: Int
    public let kept: Int
    public let compatible: Int
    public let restored: Int   // Re-aktivierte Originale aus Urlaubs-Modus

    public init(
        swapped: Int = 0,
        kept: Int = 0,
        compatible: Int = 0,
        restored: Int = 0
    ) {
        self.swapped = swapped
        self.kept = kept
        self.compatible = compatible
        self.restored = restored
    }

    public static func + (lhs: Self, rhs: Self) -> Self {
        .init(
            swapped:    lhs.swapped + rhs.swapped,
            kept:       lhs.kept + rhs.kept,
            compatible: lhs.compatible + rhs.compatible,
            restored:   lhs.restored + rhs.restored
        )
    }

    /// True wenn ueberhaupt etwas passiert ist (mind. ein Swap, Keep oder Restore).
    /// Alles-compatible darf der Toast schweigend ignorieren.
    public var hadAnyChange: Bool { swapped > 0 || kept > 0 || restored > 0 }
}

/// Zentrale Logik, um die Uebungen eines `TrainingPlan` auf ein neues
/// `EnvironmentType` umzuschreiben — mit Archive-statt-Delete-Semantik.
///
/// **Archive statt Delete:**
/// Vor DEL-049 wurde die alte Uebung beim Swap via `modelContext.delete()`
/// hart entfernt — und cascade-loeschte ihre `ExerciseLog`-Historie gleich
/// mit. Das war fuer den "Urlaubs-Modus"-Workflow inakzeptabel: User wechselt
/// kurz zu BW und verliert dauerhaft seine Gym-Bestleistungen.
///
/// Stattdessen markieren wir die alte Uebung jetzt mit `isArchived = true`
/// und setzen auf der neuen Ersatz-Uebung `swappedFromOriginal` auf die
/// archivierte Original-Instanz. `TrainingDay.activeExercises` filtert
/// archivierte Eintraege aus der UI. Beim Rueckweg ("Profil zurueck auf
/// Gym") laeuft `restoreOriginals(...)` und reaktiviert sie.
///
/// Algorithmus pro Uebung in `migrate(...)`:
///   * `.stayCompatible`: Uebung ist nativ im neuen Env nutzbar → kein Swap.
///   * `.swap(spec)`: Alte Uebung → `isArchived = true`. Neue Ersatz-Uebung
///     bekommt `swappedFromOriginal = old`. orderIndex wird vom alten
///     uebernommen, sodass die Anzeige-Reihenfolge gleich bleibt.
///   * `.keep`: Kein Mapping → Uebung bleibt aktiv und unveraendert.
public enum PlanEnvironmentMigrator {

    /// Wendet die Migration auf EINEN Plan an und liefert die Counts zurueck.
    /// `plan.targetEnvironment` wird NICHT modifiziert — der Caller (UI)
    /// hat das in der Regel bereits gesetzt, bevor er hier landet.
    ///
    /// Wenn fuer eine Original-Uebung bereits eine *aktive*
    /// Ersatz-Variante existiert (z.B. Doppel-Swap Gym→Home→Gym ist
    /// inzwischen wieder Gym), wird das im Algorithmus toleriert — wir
    /// archivieren nur Uebungen, die im neuen Env NICHT kompatibel sind.
    public static func migrate(
        plan: TrainingPlan,
        toEnvironment newEnv: EnvironmentType,
        modelContext: ModelContext,
        reserving pick: (day: TrainingDay, name: String)? = nil,
        leaving isLeftAsIs: (Exercise) -> Bool = { _ in false }
    ) -> PlanEnvironmentSwapResult {
        var swapped = 0
        var kept = 0
        var compatible = 0

        for day in plan.days {
            retireSupersededCopies(in: day)
            // Snapshot der AKTIVEN Uebungen (archivierte rueckwirkend zu
            // beruehren waere boese — die sind absichtlich aus dem aktiven
            // Slot raus).
            let snapshot = day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }
            let identities = snapshot.map { $0.catalogIdentity(in: modelContext) }
            // Namen im Tag (Originale und schon gewaehlte Ersatzuebungen): kein Ersatz darf eine Dublette erzeugen.
            // Katalog-Zeilen zaehlen mit ihrem kanonischen Namen, sonst blockiert eine Zeile mit altem Namen ihren Ersatz nicht.
            var taken = Set(zip(snapshot, identities).map { $1.catalogName ?? $0.name })
            // "Plan umstellen" legt die gewaehlte Uebung danach selbst an: kein Ersatz darf sie vorwegnehmen.
            if let pick, pick.day === day { taken.insert(pick.name) }
            for (exercise, identity) in zip(snapshot, identities) {
                if isLeftAsIs(exercise) { continue }
                if case .catalog(let slug) = identity {
                    switch ExerciseLibraryData.resolveAlternative(
                        forSlug: slug,
                        targetEnvironment: newEnv,
                        excluding: taken
                    ) {
                    case .swap(let altSpec):
                        // DEL-049 ARCHIVE: alte Uebung NICHT loeschen, sondern
                        // zur Seite legen. Logs bleiben dran. Order-Index der
                        // alten Uebung wandert auf die neue, damit die Anzeige-
                        // Reihenfolge konsistent bleibt.
                        let originalOrderIndex = exercise.orderIndex
                        exercise.isArchived = true

                        let newExercise = Exercise(
                            name: altSpec.name,
                            sets: exercise.sets,
                            repsMin: exercise.repsMin,
                            repsMax: exercise.repsMax,
                            restSeconds: exercise.restSeconds,
                            notes: exercise.notes,
                            suggestedWeight: nil,   // andere Uebung → Last neu kalibrieren
                            orderIndex: originalOrderIndex,
                            targetRir: exercise.targetRir,
                            weightReducedNote: exercise.weightReducedNote,
                            isCardio: altSpec.isCardio,
                            isTimeBased: altSpec.isTimeBased,
                            isArchived: false,
                            swappedFromOriginal: exercise,
                            // Review PL2-01: was der Nutzer eingestellt hat, bleibt; was zur neuen Uebung gehoert,
                            // kommt aus dem Katalog.
                            smartProgressionEnabled: exercise.smartProgressionEnabled,
                            progressionStep: exercise.progressionStep,
                            isCompound: altSpec.isSystemCompound,
                            targetDistanceKm: altSpec.isCardio ? exercise.targetDistanceKm : nil,
                            targetDurationMinutes: altSpec.isCardio ? exercise.targetDurationMinutes : nil,
                            supersetId: exercise.supersetId,
                            role: exercise.role,
                            systemicFatigueFactor: altSpec.systemicFatigueFactor,
                            localMuscleDamageFactor: altSpec.localMuscleDamageFactor,
                            cnsDemandFactor: altSpec.cnsDemandFactor,
                            axialLoadFactor: altSpec.axialLoadFactor,
                            technicalComplexityFactor: altSpec.technicalComplexityFactor,
                            recoveryClass: altSpec.recoveryClass,
                            primaryMuscle: altSpec.primaryMuscle,
                            day: day
                        )
                        newExercise.enduranceSportKind = altSpec.enduranceSportKind
                        modelContext.insert(newExercise)
                        taken.insert(altSpec.name)
                        swapped += 1
                    case .keep:
                        // Keine Alternative. Was der Ort hat, bleibt: stillgelegte Katalog-Uebungen melden nie
                        // `.stayCompatible` (Review PL2-03).
                        if ExerciseLibraryData.isCompatibleWith(slug: slug, environment: newEnv) {
                            compatible += 1
                        } else {
                            // archivedByEnvironmentChange=true ermoeglicht Restore beim Rueckweg.
                            exercise.isArchived = true
                            exercise.archivedByEnvironmentChange = true
                            kept += 1
                        }
                    case .stayCompatible:
                        compatible += 1
                    }
                } else {
                    if fitsAsCustom(exercise, in: newEnv) {
                        compatible += 1
                    } else {
                        exercise.isArchived = true
                        exercise.archivedByEnvironmentChange = true
                        kept += 1
                    }
                }
            }
        }

        return PlanEnvironmentSwapResult(
            swapped: swapped, kept: kept, compatible: compatible
        )
    }

    /// Setzt `plan.targetEnvironment` auf den neuen Wert UND fuehrt die
    /// Migration durch. Aggregiert die Counts ueber alle Plaene und meldet,
    /// wie viele Plaene tatsaechlich beruehrt wurden.
    @discardableResult
    public static func migrateAll(
        plans: [TrainingPlan],
        toEnvironment newEnv: EnvironmentType,
        modelContext: ModelContext,
        leaving isLeftAsIs: (Exercise) -> Bool = { _ in false }
    ) -> (plansTouched: Int, result: PlanEnvironmentSwapResult) {
        var aggregate = PlanEnvironmentSwapResult()
        var touched = 0
        for plan in plans {
            guard plan.days.contains(where: { !$0.activeExercises.isEmpty }) else {
                plan.targetEnvironment = newEnv
                continue
            }
            plan.targetEnvironment = newEnv
            let r = migrate(plan: plan, toEnvironment: newEnv, modelContext: modelContext, leaving: isLeftAsIs)
            aggregate = aggregate + r
            touched += 1
        }
        return (touched, aggregate)
    }

    // MARK: - DEL-049 Restore

    /// Holt zurueck, was im neuen Env wieder passt (Regel: `ExerciseRestorePlanner`): je Platz die aelteste
    /// passende Uebung der Ersatz-Kette, auch ueber mehrere Ortswechsel hinweg, sowie ersatzlos ausgeblendete
    /// Uebungen (`archivedByEnvironmentChange`). Die dadurch ueberfluessigen Ersatz-Uebungen werden geloescht,
    /// ihre Logs bleiben erhalten (`.nullify`).
    @discardableResult
    public static func restoreOriginals(
        plan: TrainingPlan,
        toEnvironment newEnv: EnvironmentType,
        modelContext: ModelContext
    ) -> PlanEnvironmentSwapResult {
        let steps = restoreSteps(for: plan, in: newEnv)
        // Vor der Schleife festhalten: sie blendet die Originale ein und die Ersatzzeilen aus.
        let wereHidden = steps.filter { $0.current.isArchived }.map(\.restore)
        let rows = plan.days.flatMap(\.exercises)
        for step in steps {
            step.restore.isArchived = false
            step.restore.archivedByEnvironmentChange = false
            step.restore.orderIndex = step.current.orderIndex
            // `swappedFromOriginal` hat keine Gegenrichtung: ein Verweis auf eine geloeschte Zeile (etwa ein
            // "nur dieses Training"-Austausch) wuerde sonst ins Leere zeigen.
            let obsolete = Set(step.obsolete.map(\.persistentModelID))
            for row in rows where row.swappedFromOriginal.map({ obsolete.contains($0.persistentModelID) }) ?? false {
                row.swappedFromOriginal = row === step.restore ? nil : step.restore
            }
            for exercise in step.obsolete {
                // Bis zum Speichern bleibt die Zeile in `day.exercises`: archiviert zaehlt sie nicht mehr als aktiv, und
                // ohne die Markierung wird sie auch nicht wieder zum Zurueckholen angeboten.
                exercise.isArchived = true
                exercise.archivedByEnvironmentChange = false
                modelContext.delete(exercise)
            }
        }
        // Erst jetzt: die ersetzten Zeilen zaehlen nicht mehr als sichtbar. Wurde umsortiert oder geloescht, waehrend
        // eine Zeile ausgeblendet war, ist ihre Nummer inzwischen vergeben. Vorrang hat nur, was ausgeblendet war: ein
        // ersetzter Platz war sichtbar und reiht sich mit den anderen sichtbaren ein.
        for day in plan.days where steps.contains(where: { $0.restore.day === day }) {
            // Erst die Verweise auf von Hand neu angelegte Uebungen loesen, sonst zaehlt ihr Ersatz noch zum Supersatz.
            retireSupersededCopies(in: day)
            day.shiftDuplicateOrderIndices(keeping: wereHidden.filter { $0.day === day })
        }
        return PlanEnvironmentSwapResult(restored: steps.count)
    }

    /// Holt zurueck, was passt, und passt danach an, was immer noch nicht passt (dieselbe Regel "passt" wie beim
    /// Zurueckholen). So blockiert eine unpassende Uebung nicht das Zurueckholen der anderen.
    @discardableResult
    public static func restoreAndAdapt(
        plan: TrainingPlan,
        toEnvironment newEnv: EnvironmentType,
        modelContext: ModelContext,
        reserving pick: (day: TrainingDay, name: String)? = nil
    ) -> PlanEnvironmentSwapResult {
        restoreOriginals(plan: plan, toEnvironment: newEnv, modelContext: modelContext)
            + migrate(plan: plan, toEnvironment: newEnv, modelContext: modelContext, reserving: pick) {
                isOriginalCompatible($0, with: newEnv)
            }
    }

    /// Bulk-Restore fuer DEL-047/049: setzt `plan.targetEnvironment`, holt das Original-Setup zurueck und passt den
    /// Rest an.
    @discardableResult
    public static func restoreAll(
        plans: [TrainingPlan],
        toEnvironment newEnv: EnvironmentType,
        modelContext: ModelContext
    ) -> (plansTouched: Int, result: PlanEnvironmentSwapResult) {
        var aggregate = PlanEnvironmentSwapResult()
        var touched = 0
        for plan in plans {
            let beforeRestoreCount = plan.days.reduce(0) { $0 + $1.archivedExercises.count }
            plan.targetEnvironment = newEnv
            let r = restoreAndAdapt(plan: plan, toEnvironment: newEnv, modelContext: modelContext)
            aggregate = aggregate + r
            if r.hadAnyChange || beforeRestoreCount > 0 {
                touched += 1
            }
        }
        return (touched, aggregate)
    }

    /// Wiederherstellen statt anpassen: nur, wenn sich der Ort wirklich aendert und es etwas zurueckzuholen gibt.
    /// Die Einstellungen geben den bisherigen Ort des Profils als `previousEnv` mit: die Geraete-Anpassung laesst den
    /// Ort im Plan stehen, fuer den Nutzer aendert er sich trotzdem.
    public static func shouldRestore(
        plan: TrainingPlan,
        toEnvironment newEnv: EnvironmentType,
        profileMovedFrom previousEnv: EnvironmentType? = nil
    ) -> Bool {
        (plan.targetEnvironment != newEnv || (previousEnv ?? newEnv) != newEnv)
            && hasRestorableOriginals(plan: plan, forEnvironment: newEnv)
    }

    /// Tageseditor, "Plan umstellen": stellt den Plan um und meldet, ob das die gewaehlte Uebung schon in den Tag
    /// gebracht hat - dann legt der Aufrufer sie nicht noch einmal an.
    public static func switchPlan(
        _ plan: TrainingPlan,
        toEnvironment newEnv: EnvironmentType,
        adding template: ExerciseTemplate,
        to day: TrainingDay,
        modelContext: ModelContext
    ) -> (result: PlanEnvironmentSwapResult, broughtPick: Bool) {
        // Zeilen ohne Vorlagen-ID koennen noch einen frueheren Namen tragen: dafuer der Katalog-Eintrag.
        let slug = template.isCustom ? nil : template.catalogSlug
        func dayHasPick() -> Bool {
            day.activeExercises.contains { row in
                row.exerciseTemplateID == template.id || row.name == template.name
                    || (slug != nil && row.catalogIdentity(in: modelContext) == .catalog(slug: slug))
            }
        }
        let had = dayHasPick()
        let restores = shouldRestore(plan: plan, toEnvironment: newEnv)
        plan.targetEnvironment = newEnv
        let pick = (day: day, name: slug.flatMap { ExerciseLibraryData.bySlug[$0]?.name } ?? template.name)
        let result = restores
            ? restoreAndAdapt(plan: plan, toEnvironment: newEnv, modelContext: modelContext, reserving: pick)
            : migrate(plan: plan, toEnvironment: newEnv, modelContext: modelContext, reserving: pick)
        return (result, !had && dayHasPick())
    }

    /// Fuer mehrere Plaene auf einmal ohne Rueckfrage je Plan (Einstellungen: alle, Plan-Editor: die anderen):
    /// je Plan wiederherstellen (`shouldRestore`), sonst anpassen - mit derselben Regel "passt" wie beim Zurueckholen,
    /// sonst blendet "Wiederherstellen" in Plaenen ohne Original Uebungen aus, die der Ort hat.
    @discardableResult
    public static func restoreOrMigrateAll(
        plans: [TrainingPlan],
        toEnvironment newEnv: EnvironmentType,
        profileMovedFrom previousEnv: EnvironmentType? = nil,
        modelContext: ModelContext
    ) -> (plansTouched: Int, result: PlanEnvironmentSwapResult) {
        var aggregate = PlanEnvironmentSwapResult()
        var touched = 0
        for plan in plans {
            let outcome = shouldRestore(plan: plan, toEnvironment: newEnv, profileMovedFrom: previousEnv)
                ? restoreAll(plans: [plan], toEnvironment: newEnv, modelContext: modelContext)
                : migrateAll(plans: [plan], toEnvironment: newEnv, modelContext: modelContext) {
                    isOriginalCompatible($0, with: newEnv)
                }
            aggregate = aggregate + outcome.result
            touched += outcome.plansTouched
        }
        return (touched, aggregate)
    }

    // MARK: - Dry-Run Previews (keine Mutation)

    public static func previewMigrateAll(
        plans: [TrainingPlan],
        toEnvironment newEnv: EnvironmentType
    ) -> [EnvSwapPlanPreview] {
        previewMigrate(plans, toEnvironment: newEnv, after: nil)
    }

    private static func previewMigrate(
        _ plans: [TrainingPlan],
        toEnvironment newEnv: EnvironmentType,
        after restore: [RestoreStep]?
    ) -> [EnvSwapPlanPreview] {
        plans.compactMap { plan -> EnvSwapPlanPreview? in
            guard plan.days.contains(where: { !$0.activeExercises.isEmpty }) else { return nil }
            let changes = previewAdaptation(of: plan, toEnvironment: newEnv, after: restore)
            guard !changes.swaps.isEmpty || !changes.archived.isEmpty else { return nil }
            return EnvSwapPlanPreview(planName: plan.name, swaps: changes.swaps, archived: changes.archived)
        }
    }

    /// Was `migrate` an einem Plan aendern wuerde. Mit `restore` (auch leer) so, wie `restoreAndAdapt` es danach
    /// vorfindet: ersetzte Zeilen sind weg, die zurueckkommenden belegen ihren Namen, Passendes bleibt.
    private static func previewAdaptation(
        of plan: TrainingPlan,
        toEnvironment newEnv: EnvironmentType,
        after restore: [RestoreStep]? = nil
    ) -> (swaps: [EnvSwapPlanPreview.Swap], archived: [String]) {
        let steps = restore ?? []
        let leaving = Set(steps.flatMap { [$0.current] + $0.obsolete }.map(\.persistentModelID))
        let returning = Set(steps.map { $0.restore.persistentModelID })
        var swaps: [EnvSwapPlanPreview.Swap] = []
        var archived: [String] = []
        for day in plan.days {
            let active = day.activeExercises
                .filter { !leaving.contains($0.persistentModelID) }
                .sorted(by: { $0.orderIndex < $1.orderIndex })
            let identities = active.map { $0.catalogIdentity() }
            let coming = day.exercises.filter { returning.contains($0.persistentModelID) }
            var taken = Set(zip(active, identities).map { $1.catalogName ?? $0.name })
            taken.formUnion(coming.map { $0.catalogIdentity().catalogName ?? $0.name })
            for (exercise, identity) in zip(active, identities) {
                if restore != nil && isOriginalCompatible(exercise, with: newEnv) { continue }
                if case .catalog(let slug) = identity {
                    switch ExerciseLibraryData.resolveAlternative(forSlug: slug, targetEnvironment: newEnv, excluding: taken) {
                    case .swap(let spec):
                        swaps.append(.init(original: exercise.name, replacement: spec.name))
                        taken.insert(spec.name)
                    case .keep:
                        if !ExerciseLibraryData.isCompatibleWith(slug: slug, environment: newEnv) {
                            archived.append(exercise.name)
                        }
                    case .stayCompatible:
                        break
                    }
                } else if !fitsAsCustom(exercise, in: newEnv) {
                    archived.append(exercise.customName ?? exercise.name)
                }
            }
        }
        return (swaps, archived)
    }

    /// Vorschau zu `restoreOrMigrateAll`, Plan fuer Plan nach derselben Regel.
    public static func previewRestoreOrMigrateAll(
        plans: [TrainingPlan],
        toEnvironment newEnv: EnvironmentType,
        profileMovedFrom previousEnv: EnvironmentType? = nil
    ) -> [EnvSwapPlanPreview] {
        plans.flatMap { plan in
            shouldRestore(plan: plan, toEnvironment: newEnv, profileMovedFrom: previousEnv)
                ? previewRestoreAll(plans: [plan], toEnvironment: newEnv)
                : previewMigrate([plan], toEnvironment: newEnv, after: [])
        }
    }

    /// "swaps" = temporärer-Name → Original-Name; "restored" = reaktivierte .keep-Exercises.
    public static func previewRestoreAll(
        plans: [TrainingPlan],
        toEnvironment newEnv: EnvironmentType
    ) -> [EnvSwapPlanPreview] {
        plans.compactMap { plan -> EnvSwapPlanPreview? in
            let steps = restoreSteps(for: plan, in: newEnv)
            var swaps: [EnvSwapPlanPreview.Swap] = []
            var restored: [String] = []
            for step in steps {
                if step.current.isArchived {
                    restored.append(step.restore.customName ?? step.restore.name)
                } else {
                    swaps.append(.init(original: step.current.name, replacement: step.restore.name))
                }
            }
            let adapted = previewAdaptation(of: plan, toEnvironment: newEnv, after: steps)
            swaps += adapted.swaps
            guard !swaps.isEmpty || !restored.isEmpty || !adapted.archived.isEmpty else { return nil }
            return EnvSwapPlanPreview(planName: plan.name, swaps: swaps, archived: adapted.archived, restored: restored)
        }
    }

    /// Schnell-Check: hat dieser Plan mindestens eine Uebung die beim Restore
    /// reaktiviert werden könnte (Swap-Original oder .keep-archivierte)?
    /// Wird vom UI benutzt, um zwischen "anpassen?"- und "wiederherstellen?"-Prompt zu entscheiden.
    public static func hasRestorableOriginals(
        plan: TrainingPlan,
        forEnvironment env: EnvironmentType
    ) -> Bool {
        !restoreSteps(for: plan, in: env).isEmpty
    }

    public static func hasAnyRestorableOriginals(
        plans: [TrainingPlan],
        forEnvironment env: EnvironmentType
    ) -> Bool {
        plans.contains { hasRestorableOriginals(plan: $0, forEnvironment: env) }
    }

    // MARK: - Helpers

    private typealias RestoreStep = (current: Exercise, restore: Exercise, obsolete: [Exercise])

    /// Die eine Antwort fuer Rueckfrage, Vorschau und Restore: `current` steht jetzt am Platz (aktiv oder
    /// ausgeblendet), `restore` kommt zurueck, `obsolete` wird geloescht.
    private static func restoreSteps(
        for plan: TrainingPlan,
        in env: EnvironmentType
    ) -> [RestoreStep] {
        let exercises = plan.days.flatMap(\.exercises).sorted { $0.orderIndex < $1.orderIndex }
        let byID = Dictionary(exercises.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = exercises.map {
            ExerciseRestorePlanner.Row(
                id: $0.persistentModelID,
                originalID: $0.swappedFromOriginal?.persistentModelID,
                isArchived: $0.isArchived,
                isHiddenByChange: $0.archivedByEnvironmentChange
            )
        }
        let restores = ExerciseRestorePlanner.plan(rows: rows) { id in
            byID[id].map { isOriginalCompatible($0, with: env) } ?? false
        }
        var steps: [RestoreStep] = restores.compactMap { step in
            guard let current = byID[step.current], let restore = byID[step.restore] else { return nil }
            return (current, restore, step.obsolete.compactMap { byID[$0] })
        }
        // `firstDuplicate` streicht den spaeteren Schritt. Ein ausgeblendeter Ersatz steht deshalb hinten: die selbst
        // angelegte gleiche Uebung geht ihm vor. Ein noch sichtbarer Ersatz behaelt seinen Platz in der Reihe.
        func yields(_ step: RestoreStep) -> Bool { step.current.isArchived && step.restore.swappedFromOriginal != nil }
        steps = steps.filter { !yields($0) } + steps.filter(yields)
        // Ein gestrichener Schritt laesst seine Zeilen stehen, die dann wieder andere sperren koennen.
        while let index = firstDuplicate(in: steps, among: exercises) { steps.remove(at: index) }
        return steps
    }

    /// Nichts kommt zurueck, was der Tag danach schon zeigt. Zwei echte Originale (im Tageseditor doppelt angelegt)
    /// kommen beide zurueck: untereinander sperren sie sich nur, wenn eines der beiden ein Ersatz ist.
    private static func firstDuplicate(in steps: [RestoreStep], among exercises: [Exercise]) -> Int? {
        let leaving = Set(steps.flatMap { [$0.current] + $0.obsolete }.map(\.persistentModelID))
        let staying = exercises.filter { !$0.isArchived && !leaving.contains($0.persistentModelID) }
        return steps.indices.first { index in
            let back = steps[index].restore
            let key = exerciseKey(back)
            func isSame(_ row: Exercise) -> Bool { row.day === back.day && exerciseKey(row) == key }
            return staying.contains(where: isSame) || steps[..<index].contains {
                isSame($0.restore) && (back.swappedFromOriginal != nil || $0.restore.swappedFromOriginal != nil)
            }
        }
    }

    /// Eine Uebung, die der Nutzer selbst wieder in den Tag gelegt hat, ersetzt ihre aeltere Zeile: die verliert die
    /// Markierung bzw. ihren Platz hinter dem Ersatz, sonst kaeme sie nach weiteren Ortswechseln daneben zurueck.
    /// Nur zu Beginn einer Aktion aufrufen: mittendrin sieht ein halb angepasstes Paar wie neu angelegt aus.
    static func retireSupersededCopies(in day: TrainingDay) {
        let readded = Set(day.activeExercises.filter { $0.swappedFromOriginal == nil }.map(exerciseKey))
        func isSuperseded(_ row: Exercise) -> Bool {
            row.isArchived && row.swappedFromOriginal == nil && readded.contains(exerciseKey(row))
        }
        // Nur entlang der Ketten, die zurueckgeholt werden koennen: Zeilen aus Einheiten behalten ihren Verweis.
        for head in day.exercises where !head.isArchived || head.archivedByEnvironmentChange {
            var row = head
            var above = [head]
            while let original = row.swappedFromOriginal {
                if isSuperseded(original) {
                    row.swappedFromOriginal = nil
                    // Den Supersatz hatten die Ersatzzeilen nur als Vertreter des Originals, die ganze Kette.
                    for member in above where member.supersetId == original.supersetId { member.supersetId = nil }
                }
                row = original
                above.append(row)
            }
        }
        for row in day.exercises where row.archivedByEnvironmentChange && isSuperseded(row) {
            row.archivedByEnvironmentChange = false
        }
    }

    /// Unter diesem Namen sind zwei Zeilen dieselbe Uebung - wie `taken` beim Anpassen.
    private static func exerciseKey(_ exercise: Exercise) -> String {
        exercise.catalogIdentity().catalogName ?? exercise.name
    }

    /// Eigene Uebung beim Anpassen: das eigene `equipment` entscheidet. Ohne Angabe nur im Studio vorhanden (dort ist
    /// alles da), sonst lieber ausblenden als ein fehlendes Geraet verlangen.
    private static func fitsAsCustom(_ exercise: Exercise, in env: EnvironmentType) -> Bool {
        env == .gym || (exercise.equipment.map { ExerciseLibraryData.isEquipment($0, compatibleWith: env) } ?? false)
    }

    /// Prüft ob eine Swap-Original-Exercise im Ziel-Env kompatibel ist.
    /// Katalog-Exercises: ExerciseLibraryData über den Slug (inkl. equipmentRequirement); Zuordnung siehe
    /// `Exercise.catalogIdentity` (Vorlagen-ID vor Name, korrekt auch bei Namenskollisionen).
    private static func isOriginalCompatible(
        _ exercise: Exercise,
        with env: EnvironmentType
    ) -> Bool {
        switch exercise.catalogIdentity() {
        case .catalog(let slug):
            return ExerciseLibraryData.isCompatibleWith(slug: slug, environment: env)
        case .custom:
            // Nil equipment = unbekannt → als kompatibel werten (kein stiller Datenverlust).
            return exercise.equipment.map { ExerciseLibraryData.isEquipment($0, compatibleWith: env) } ?? true
        }
    }
}
#endif
