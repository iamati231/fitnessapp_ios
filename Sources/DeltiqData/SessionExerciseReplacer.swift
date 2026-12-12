#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Austausch einer Uebung im LAUFENDEN Workout (`ActiveWorkoutView`, Geraet fehlt oder ist besetzt).
///
/// **Der Ersatz ist eine eigene, echte `Exercise`-Zeile** (`ProgramInstantiator.makeExercise`, derselbe Weg wie
/// `PlanEquipmentAdaptationApplier.apply`) - nie ein Umbenennen des Originals und nie ein Loggen gegen das Original.
/// Dadurch tragen Saetze, Historie, Stats und PRs ueber die vorhandenen Snapshot-Felder von `ExerciseLog` den NAMEN DES
/// ERSATZES, die Logs/PRs des Originals bleiben unangetastet und es braucht keinen Sonderfall in Stats/PR-Code
/// (`PersonalRecordSync.rebuild` wird nie aufgerufen; `recordPRs` beim Abschluss deckt den Ersatz ab). Der Ersatz traegt die
/// `exerciseTemplateID` der EINDEUTIGEN Katalog-Vorlage (wie eine Picker-Zeile), damit dieselbe Katalog-Uebung nicht je nach
/// Herkunft zwei Rekord-Historien bekommt; bestehende Historien werden dabei weder umgeschrieben noch zusammengefuehrt.
///
/// Wie weit der Austausch reicht, bestimmt `ExerciseReplacementScope`:
///   * `.thisSessionOnly`: der Ersatz liegt ARCHIVIERT am Tag (unsichtbar im Plan), das Original bleibt aktiv.
///     `SessionContentResolver.liveExercises` loest den Snapshot-Eintrag auch nach einer Wiederaufnahme auf ihn auf.
///   * `.permanentInPlan`: das Original wird archiviert (nie geloescht), der Ersatz ist aktiv an seiner Stelle.
///   * `.permanentAndExcludeEquipment`: wie `.permanentInPlan`, zusaetzlich `.unavailable` im Geraete-Profil.
///
/// **Bewusst KEIN `swappedFromOriginal` bei dauerhaften Austauschen:** `PlanEnvironmentMigrator.restoreOriginals`
/// (Pfad A) macht jede AKTIVE Zeile mit diesem Link rueckgaengig, sobald das Original zur Umgebung passt - ein
/// Umgebungswechsel wuerde die ausdrueckliche, dauerhafte Entscheidung des Nutzers still zuruecknehmen. Der archivierte
/// Original ohne Link wird von keinem Restore-Pfad angefasst. Nur der archivierte Session-Ersatz traegt den Link
/// (Herkunft, "-> KG"-Hinweis in `SetRow`); archivierte Zeilen sind fuer den Restore unsichtbar.
@MainActor
public enum SessionExerciseReplacer {

    /// Darf diese Uebung JETZT getauscht werden? Nur in einer offenen Plan-Session mit lesbarem Snapshot und nur, solange
    /// noch kein Satz dieser Uebung geloggt ist: bereits geloggte Saetze gehoeren zum Original, ein Tausch danach
    /// spaltete Historie und PRs. (Ungeloggt-Machen der Saetze schaltet den Tausch wieder frei.)
    public static func canReplace(_ exercise: Exercise, in session: WorkoutSession) -> Bool {
        guard !session.isCompleted, !session.isAdHoc, session.day != nil,
              case .available = session.contentSnapshotState
        else { return false }
        return !session.logs.contains { $0.exercise == exercise }
    }

    /// Tauscht `original` (die Live-Zeile des Eintrags `entry`) gegen `alternative`. Alles oder nichts: bei `nil` ist weder
    /// am Plan, noch am Snapshot, noch am Geraete-Profil etwas veraendert. Ein Fehlschlag haelt nichts Halbes zurueck.
    /// `profile` wird nur fuer `.permanentAndExcludeEquipment` gebraucht.
    @discardableResult
    public static func replace(
        _ entry: TrainingDayContentSnapshot.ExerciseEntry,
        liveExercise original: Exercise,
        with alternative: ExerciseTemplateSpec,
        scope: ExerciseReplacementScope,
        in session: WorkoutSession,
        profile: UserBodyProfile?,
        context: ModelContext
    ) -> Exercise? {
        guard canReplace(original, in: session), let day = session.day,
              case .available(let snapshot) = session.contentSnapshotState
        else { return nil }
        // Veraltete Anfrage (z. B. ein zweiter Tipp, solange der Dialog noch ausblendet): der Eintrag gehoert inzwischen zu
        // einem frueheren Austausch. Ein zweiter Tausch gegen die alte Zeile liesse zwei aktive Zeilen am Platz zurueck.
        if let current = snapshot.exercises.first(where: { $0.orderIndex == entry.orderIndex }),
           current.instanceID != entry.instanceID { return nil }
        // Ohne Profil laesst sich das Geraet nicht ausschliessen - dann lieber gar nicht tauschen als halb.
        if scope.excludedEquipment != nil, profile == nil { return nil }

        // Dosierung aus dem EINGEFRORENEN Eintrag der Session, nicht aus der (ggf. extern geaenderten) Live-Zeile.
        let adjusted = ExerciseAlternativeFinder.adjustedSpec(
            replacing: entry.planSpec,
            with: alternative,
            alongside: snapshot.exercises.filter { $0.orderIndex != entry.orderIndex }.map(\.planSpec),
            experience: ExerciseLibraryData.byName[entry.nameSnapshot]?.difficultyLevel
        )
        // Die Zeile, die der PLAN tatsaechlich traegt: nach einem frueheren "nur diese Session"-Austausch ist `original`
        // selbst archiviert, der Plan traegt weiter dessen Vorgaenger.
        let planRow = (original.isArchived ? original.swappedFromOriginal : nil) ?? original

        let (timeBasedNames, compoundNames) = ProgramInstantiator.libraryLookupNames()
        let replacement = ProgramInstantiator.makeExercise(
            from: adjusted,
            orderIndex: planRow.orderIndex,
            timeBasedNames: timeBasedNames,
            compoundNames: compoundNames,
            librarySpecByName: ProgramInstantiator.libraryLookupSpecs(),
            day: day
        )
        replacement.supersetId = planRow.supersetId
        // Dieselbe stabile Identitaet wie eine Zeile, die der Picker einfuegt (`template.id` der Katalog-Vorlage). Ohne sie
        // gruppiert `PRDetector` (ID- und Namens-Attempts bewusst getrennt) dieselbe Katalog-Uebung je nach Herkunft in zwei
        // Rekord-Historien. Nur bei eindeutiger Katalog-Vorlage; sonst bleibt es namensbasiert (kein Raten, keine neue ID).
        replacement.exerciseTemplateID = ExerciseTemplate.uniqueCatalogTemplateID(named: replacement.name, in: context)

        let previousPlanRowArchived = planRow.isArchived
        let previousEquipmentProfile = profile?.equipmentProfile
        let previousEquipmentPreferences = profile?.equipmentPreferences

        replacement.isArchived = !scope.changesPlan
        if scope.changesPlan {
            planRow.isArchived = true
        } else {
            replacement.swappedFromOriginal = planRow
        }
        context.insert(replacement)
        if let item = scope.excludedEquipment {
            profile?.setEquipmentAvailability(.unavailable, for: item)
        }

        // EIN Save fuer Austausch, Snapshot und Geraete-Profil.
        guard TrainingDayContentSnapshotWriter.recordExerciseReplaced(
            atOrderIndex: entry.orderIndex, with: replacement, in: session, context: context
        ) else {
            // Wie `PlanGeneratorInstantiator.revert`: bei einem frisch eingefuegten Objekt reicht `delete` allein nicht,
            // die Relationship-Seite haelt es bis zum naechsten Save.
            day.exercises.removeAll { $0 === replacement }
            context.delete(replacement)
            planRow.isArchived = previousPlanRowArchived
            if scope.excludedEquipment != nil, let profile, let previousEquipmentProfile, let previousEquipmentPreferences {
                profile.equipmentProfile = previousEquipmentProfile
                profile.equipmentPreferences = previousEquipmentPreferences
            }
            return nil
        }
        return replacement
    }
}
#endif
