#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// P5.1 (docs/NEUE_SPEZIFIKATION_P0_AUDIT.md): bringt die praezise, per-Uebung
/// arbeitende Equipment-Substitutions-Engine (`PlanEquipmentChecker`/
/// `ExerciseSubstitutionEngine`, Smart-Onboarding-Epic Phase 5 — bisher nur VOR
/// der Instanziierung genutzt, in `TemplatePreviewView`/`PlanBuilderView`) auf
/// einen bereits EXISTIERENDEN, live gespeicherten `TrainingPlan` an.
///
/// **Warum ein eigener Typ statt `PlanEnvironmentMigrator` zu erweitern?**
/// `PlanEnvironmentMigrator` loest ausschliesslich gegen `EnvironmentType`
/// (grobe Orts-Kompatibilitaetstabelle, `ExerciseLibraryData.resolveAlternative`).
/// Diese Aufgabe hier loest gegen ein echtes `UserEquipmentProfile` (praezise
/// Pro-Item-Anforderungen) ueber die reviewte Regel-Engine — andere Eingabe,
/// andere Entscheidungslogik, gleiches Archive-statt-Delete-Prinzip. Ein
/// gemeinsamer Typ muesste beide Entscheidungswege ohnehin per Flag trennen;
/// getrennte Typen halten jede Datei auf genau eine Zustaendigkeit fokussiert
/// (gleiche Trennung wie `PlanEquipmentChecker`/`ExerciseSubstitutionEngine`
/// selbst in Core).
///
/// **Archive statt Delete:** identisches Prinzip wie `PlanEnvironmentMigrator`
/// — die alte Uebung wird NICHT geloescht (das wuerde ihre
/// `ExerciseLog`-Historie per Cascade mitreissen), sondern `isArchived = true`
/// gesetzt; die neue Ersatz-Uebung traegt `swappedFromOriginal` auf das
/// archivierte Original. `TrainingDay.activeExercises` blendet archivierte
/// Eintraege aus der UI aus. Ein geaendertes Equipment holt nichts zurueck; ein
/// spaeterer Ortswechsel schon (`PlanEnvironmentMigrator.restoreOriginals`):
/// ersetzte Originale ueber den Link, ersatzlos ausgeblendete ueber
/// `archivedByEnvironmentChange`.
///
/// **`@MainActor`:** `apply(...)` nutzt `ProgramInstantiator.makeExercise`/
/// `libraryLookupNames`/`libraryLookupSpecs` — `ProgramInstantiator` selbst
/// ist `@MainActor`-isoliert. Linux' Swift-Toolchain (ohne vollstaendige
/// Concurrency-Pruefung) hat den fehlenden Isolations-Abgleich beim ersten
/// Anlauf NICHT erkannt; Xcode (Apple-CI-Fund) zu Recht schon. Der einzige
/// Aufrufer (`TrainingLocationEquipmentEditorView`, eine SwiftUI-View) laeuft
/// ohnehin bereits auf dem Main-Actor.
@MainActor
public enum PlanEquipmentAdaptationApplier {

    /// Baut eine `DaySpec` aus den AKTIVEN (nicht archivierten) Uebungen eines
    /// `TrainingDay` — archivierte Eintraege ruehren wir nicht an, exakt wie
    /// `PlanEnvironmentMigrator.migrate`.
    private static func daySpec(for day: TrainingDay) -> DaySpec {
        let exercises = day.activeExercises
            .sorted { $0.orderIndex < $1.orderIndex }
            .map { exercise in
                ExerciseSpec(
                    name: exercise.name,
                    sets: exercise.sets,
                    repsMin: exercise.repsMin,
                    repsMax: exercise.repsMax,
                    restSeconds: exercise.restSeconds,
                    targetRir: exercise.targetRir,
                    isCardio: exercise.isCardio,
                    targetDistanceKm: exercise.targetDistanceKm,
                    targetDurationMinutes: exercise.targetDurationMinutes,
                    role: exercise.role,
                    // Phase 5: die gespeicherte Einheit der Vorgabe (Burpees als Wdh. in einem Auf-Zeit-Tag),
                    // nicht der Katalog-Standard - sonst zeigt der Anpassungs-Entwurf "10-12 Sek.".
                    isTimeBased: exercise.isTimeBased
                )
            }
        return DaySpec(
            name: day.name,
            localizationKey: day.localizationKey,
            type: day.type,
            sequenceIndex: day.generatorSequenceIndex ?? 0,
            exercises: exercises,
            timeFormat: day.timeFormat,
            timeCapMinutes: day.timeCapMinutes,
            circuitRounds: day.circuitRounds,
            circuitRestSeconds: day.circuitRestSeconds,
            circuitMode: day.circuitMode
        )
    }

    /// Dieselbe Reihenfolge wird fuer `daySpec(for:)` UND fuer `apply(...)`
    /// verwendet — `ExerciseSlot.dayIndex`/`.exerciseIndex` sind reine
    /// Array-Positionen und muessen fuer beide Seiten identisch sein.
    private static func trainingDays(of plan: TrainingPlan) -> [TrainingDay] {
        plan.days
            .filter { $0.type != .rest }
            .sorted { sortKey($0) < sortKey($1) }
    }

    /// Vorlagenplaene haben keinen Tages-Index: ohne weitere Schluessel waere die Reihenfolge Zufall (Review PL2-19).
    private static func sortKey(_ day: TrainingDay) -> (Int, Int, String) {
        (day.generatorSequenceIndex ?? 0, PlanNavigator.europeanWeekdayOrder(day.weekday), day.name)
    }

    /// Die aktiven Zeilen je Tag in Slot-Reihenfolge. Einmal VOR der ersten Aenderung aufloesen: jedes
    /// Archivieren verschiebt sonst die Positionen der folgenden Slots.
    private static func activeRows(of plan: TrainingPlan) -> [[Exercise]] {
        trainingDays(of: plan).map { $0.activeExercises.sorted { $0.orderIndex < $1.orderIndex } }
    }

    /// Die Zeile eines Slots. Gleiche orderIndex-Werte haben keine feste Reihenfolge (nach einem Ersetzen oder
    /// Zurueckholen): die gemeinte Zeile kann dann an anderer Stelle derselben Gruppe stehen.
    private static func row(_ rows: [Exercise], at index: Int, named name: String) -> Exercise? {
        guard rows.indices.contains(index) else { return nil }
        let order = rows[index].orderIndex
        let fits = { (row: Exercise) in !row.isArchived && row.name == name }
        return fits(rows[index]) ? rows[index] : rows.first { $0.orderIndex == order && fits($0) }
    }

    /// Reine Statuspruefung — kein Vorschlag, keine Mutation. Grundlage fuer
    /// "muss ueberhaupt etwas angeboten werden?" ohne die (etwas teurere)
    /// Substitutions-Simulation anzustossen.
    public static func check(plan: TrainingPlan, against profile: UserEquipmentProfile) -> PlanEquipmentStatus {
        PlanEquipmentChecker.check(days: trainingDays(of: plan).map(daySpec(for:)), against: profile)
    }

    /// Simuliert eine Anpassung, OHNE zu speichern — fuer die Vorschau/
    /// Ersatzvorschlag-UI (Vorbild: `equipmentStatusBanner`/
    /// `adaptedEquipmentBanner` in `ProgramTemplatePickerView`, die denselben
    /// `PlanAdaptationDraft` fuer Templates VOR der Instanziierung anzeigen).
    public static func preview(
        plan: TrainingPlan,
        against profile: UserEquipmentProfile,
        context: SubstitutionContext,
        rules: [ReviewedSubstitutionRule] = ReviewedSubstitutionCatalog.all
    ) -> PlanAdaptationDraft {
        let days = trainingDays(of: plan).map(daySpec(for:))
        let variant = CheckedPlanVariant(
            profile: nil, days: days,
            equipmentStatus: PlanEquipmentChecker.check(days: days, against: profile)
        )
        return ExerciseSubstitutionEngine.adapt(variant: variant, rules: rules, context: context, profile: profile)
    }

    /// Materialisiert einen zuvor per `preview(...)` erzeugten (und vom User
    /// freigegebenen) Entwurf auf den LIVE-Plan. Nur die tatsaechlich in
    /// `draft.replacements` benannten Slots werden angefasst — jede andere
    /// Uebung (inkl. bereits individuell editierter Saetze/Gewichte) bleibt
    /// unberuehrt, exakt wie `PlanDraft.replaceContent` beim Builder-Pfad
    /// (P3.3) nur den gewaehlten Tag anfasst.
    ///
    /// Nutzt `ProgramInstantiator.makeExercise(...)` fuer die neue Uebung
    /// (DEL-098-Faktoren/`isCompound`/`isTimeBased` aus dem Katalog, statt
    /// defensiver Pauschal-Defaults) — dieselbe Konstruktions-Stelle, die auch
    /// frisch generierte/instanziierte Plaene nutzen.
    @discardableResult
    public static func apply(
        plan: TrainingPlan,
        draft: PlanAdaptationDraft,
        modelContext: ModelContext
    ) -> Int {
        let orderedDays = trainingDays(of: plan)
        orderedDays.forEach(PlanEnvironmentMigrator.retireSupersededCopies)
        let rows = activeRows(of: plan)
        let (timeBasedNames, compoundNames) = ProgramInstantiator.libraryLookupNames()
        let librarySpecByName = ProgramInstantiator.libraryLookupSpecs()
        var appliedCount = 0

        for replacement in draft.replacements {
            let dayIndex = replacement.slot.dayIndex
            guard orderedDays.indices.contains(dayIndex),
                  draft.adaptedDays.indices.contains(dayIndex)
            else { continue }

            let day = orderedDays[dayIndex]
            let exerciseIndex = replacement.slot.exerciseIndex
            // Der Slot muss noch dieselbe Uebung treffen, gegen die der Entwurf berechnet wurde (der Plan koennte sich
            // zwischen `preview` und `apply` veraendert haben, z.B. durch eine parallele Bearbeitung).
            guard draft.adaptedDays[dayIndex].exercises.indices.contains(exerciseIndex),
                  let original = row(rows[dayIndex], at: exerciseIndex, named: replacement.originalName)
            else { continue }

            let newSpec = draft.adaptedDays[dayIndex].exercises[exerciseIndex]
            let originalOrderIndex = original.orderIndex
            original.isArchived = true

            let newExercise = ProgramInstantiator.makeExercise(
                from: newSpec,
                orderIndex: originalOrderIndex,
                timeBasedNames: timeBasedNames,
                compoundNames: compoundNames,
                librarySpecByName: librarySpecByName,
                day: day
            )
            newExercise.swappedFromOriginal = original
            // Review PL2-04: was der Nutzer eingestellt hat, bleibt wie beim Ortswechsel. Die Rolle steckt schon im Spec.
            newExercise.supersetId = original.supersetId
            newExercise.notes = original.notes
            newExercise.smartProgressionEnabled = original.smartProgressionEnabled
            newExercise.progressionStep = original.progressionStep
            modelContext.insert(newExercise)
            appliedCount += 1
        }

        return appliedCount
    }

    /// Archiviert Uebungen, fuer die kein genehmigter Ersatz existiert
    /// (`.noApprovedSubstitute`). Gibt die archivierten Namen zurueck, damit
    /// die UI einen Konflikt-Hinweis anzeigen kann statt still zu verschwinden.
    @discardableResult
    public static func archiveUnresolved(
        plan: TrainingPlan,
        draft: PlanAdaptationDraft,
        modelContext: ModelContext
    ) -> [String] {
        // Mit Ersetzungen lief `apply` davor und hat das zu Beginn derselben Aktion erledigt.
        if draft.replacements.isEmpty { trainingDays(of: plan).forEach(PlanEnvironmentMigrator.retireSupersededCopies) }
        let rows = activeRows(of: plan)
        var archivedNames: [String] = []

        for unresolved in draft.unresolved {
            guard case .noApprovedSubstitute = unresolved.reason else { continue }
            let dayIndex = unresolved.slot.dayIndex
            let exerciseIndex = unresolved.slot.exerciseIndex
            guard rows.indices.contains(dayIndex),
                  let exercise = row(rows[dayIndex], at: exerciseIndex, named: unresolved.exerciseName)
            else { continue }
            exercise.isArchived = true
            // Gleiche Markierung wie beim Ortswechsel, damit ein passender Ort die Uebung zurueckholt.
            exercise.archivedByEnvironmentChange = true
            archivedNames.append(exercise.name)
        }

        return archivedNames
    }
}
#endif
