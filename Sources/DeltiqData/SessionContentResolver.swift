#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// P8 Stufe-2 (Session-Inhaltsvertrag, Wiederaufnahme-Isolation): wie eine
/// laufende/wiederaufgenommene `WorkoutSession` ihren eigenen, eingefrorenen
/// Tagesinhalt (`contentSnapshotState`) gegen den AKTUELLEN Stand von
/// `day.activeExercises` auflöst — unabhängig davon, ob der Live-Tag seit
/// Session-Start extern umsortiert, erweitert, verkürzt oder in den
/// Zielwerten geändert wurde (Auftrag: "eine laufende Session behält ihren
/// eigenen Inhaltsstand" gilt auch für Wiederaufnahme, nicht nur für das
/// Snapshot-JSON selbst). Entry-Reihenfolge, -Rolle und -Zielwerte sind
/// IMMER die zum Aufnahmezeitpunkt eingefrorenen (`entry`) — nie die
/// (ggf. seither extern geänderten) Live-`Exercise`-Felder.
public enum ResolvedSessionExercise: Identifiable, Sendable {
    /// Der Snapshot-Eintrag ist zweifelsfrei diesem noch existierenden
    /// Live-Objekt zugeordnet — Logging schreibt gegen `exercise` (die
    /// Beziehung/Identität bleibt erhalten, `ExerciseLog` bekommt einen
    /// echten `exercise`-Pointer), Anzeige/Zielwerte kommen aus `entry`.
    case live(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)
    /// Das Live-Objekt, aus dem dieser Eintrag stammte, existiert nicht
    /// mehr (extern gelöscht, während die Session offen war). Wird NIE
    /// stillschweigend aus der Liste entfernt — Aufrufer zeigen diesen Fall
    /// sichtbar (read-only), analog zu orphanen `ExerciseLog`s in der
    /// Historie (`ExerciseLogGrouping`). Neues Logging ist dafür bewusst
    /// NICHT vorgesehen (kein Live-Objekt, an das ein neuer Satz andocken
    /// könnte, ohne die "Snapshot-Eintrag = editierbares Live-Planobjekt"-
    /// Grenze zu verwischen) — bereits vor der Löschung erfasste Logs
    /// bleiben über ihre eigenen Snapshot-Felder unverändert sichtbar.
    case removedFromLiveDay(entry: TrainingDayContentSnapshot.ExerciseEntry)

    public var entry: TrainingDayContentSnapshot.ExerciseEntry {
        switch self {
        case .live(let entry, _): return entry
        case .removedFromLiveDay(let entry): return entry
        }
    }

    /// Stabil innerhalb EINES Snapshots (unterschiedliche Einträge haben
    /// nie denselben `orderIndex`, auch zwei gleichnamige Vorkommen nicht —
    /// siehe `TrainingDayContentSnapshot.ExerciseEntry.orderIndex`-Doku).
    public var id: Int { entry.orderIndex }

    public var exercise: Exercise? {
        if case .live(_, let exercise) = self { return exercise }
        return nil
    }
}

/// Einzige Stelle, die Player (`ActiveWorkoutView`, `TimedWorkoutPlayerView`,
/// `CircuitWorkoutPlayerView`) für "welche Übungen, in welcher Reihenfolge,
/// mit welchen Zielwerten tatsächlich trainiert werden" konsultieren.
public enum SessionContentResolver {
    /// Löst `snapshot.exercises` (sortiert nach `orderIndex`, dem
    /// Aufnahmezeitpunkt-Stand) gegen `liveExercises` auf. Matching PRIMÄR
    /// über `instanceID` (stabil über externe Umsortierungen hinweg,
    /// anders als `orderIndex` selbst); fehlt sie (Snapshot vor diesem Feld
    /// aufgenommen, oder das Live-Gegenstück trägt selbst keine) oder
    /// findet sich keine Übereinstimmung, Fallback auf
    /// `exerciseTemplateID`+`orderIndex` — das bisherige, bestmögliche
    /// Verhalten für Altbestand. Eine Live-`Exercise`, die NICHT im
    /// Snapshot vorkommt (extern seit Session-Start hinzugefügt), taucht
    /// hier nie auf — allein durch die Konstruktion (iteriert wird über
    /// `snapshot.exercises`, nie über `liveExercises`).
    public static func resolve(
        snapshot: TrainingDayContentSnapshot,
        liveExercises: [Exercise]
    ) -> [ResolvedSessionExercise] {
        snapshot.exercises
            .sorted { $0.orderIndex < $1.orderIndex }
            .map { entry in
                if let exercise = matchByInstanceID(entry, in: liveExercises)
                    ?? matchByTemplateAndOrderIndex(entry, in: liveExercises) {
                    return .live(entry: entry, exercise: exercise)
                }
                return .removedFromLiveDay(entry: entry)
            }
    }

    /// Die Live-Zeilen, gegen die eine Session ihren Snapshot aufloest: die aktiven Uebungen des Tages plus die
    /// ARCHIVIERTEN Ersatz-Zeilen, auf die ein Eintrag mit `replacesInstanceID` zeigt (Austausch "nur diese Session":
    /// der Plan behaelt das Original aktiv, die Session trainiert die archivierte Ersatz-Zeile). Ohne einen solchen
    /// Eintrag exakt `day.activeExercises` - jede andere archivierte Zeile (Urlaubs-Modus, Neu-Berechnen) bleibt
    /// ausgeblendet wie bisher.
    public static func liveExercises(for day: TrainingDay, snapshot: TrainingDayContentSnapshot) -> [Exercise] {
        let replacements = snapshot.exercises
            .filter { $0.replacesInstanceID != nil }
            .compactMap { replacementRow(for: $0, in: day.exercises) }
        return day.exercises.filter { exercise in
            !exercise.isArchived || replacements.contains { $0 === exercise }
        }
    }

    /// Die Zeile eines Austausch-Eintrags. Nach einem Backup-Restore hat jede Zeile eine neue `instanceID` (sie steht
    /// nicht im Backup): dann zaehlen Platz, Vorlagen-ID, Name und die mitgesicherte Herkunft `swappedFromOriginal`.
    /// Gleich aussehende Zeilen frueherer Einheiten tragen Saetze abgeschlossener Trainings und bleiben draussen.
    private static func replacementRow(
        for entry: TrainingDayContentSnapshot.ExerciseEntry,
        in rows: [Exercise]
    ) -> Exercise? {
        if let row = matchByInstanceID(entry, in: rows) { return row }
        let slot = rows.filter {
            $0.orderIndex == entry.orderIndex && $0.exerciseTemplateID == entry.exerciseTemplateID
                && isNamed($0, like: entry)
        }
        // Eine aktive Zeile am Platz ist der dauerhafte Austausch selbst, dann bleibt alles Archivierte draussen.
        guard slot.allSatisfy(\.isArchived) else { return nil }
        let linked = slot.filter { $0.swappedFromOriginal != nil }
        return linked.first { row in row.logs.contains { $0.session?.isCompleted == false } }
            ?? linked.first { row in !row.logs.contains { $0.session?.isCompleted == true } }
    }

    private static func isNamed(_ exercise: Exercise, like entry: TrainingDayContentSnapshot.ExerciseEntry) -> Bool {
        ExerciseLegacyNames.canonicalName(for: exercise.name)
            == ExerciseLegacyNames.canonicalName(for: entry.nameSnapshot)
    }

    private static func matchByInstanceID(
        _ entry: TrainingDayContentSnapshot.ExerciseEntry,
        in liveExercises: [Exercise]
    ) -> Exercise? {
        guard let instanceID = entry.instanceID else { return nil }
        return liveExercises.first { $0.instanceID == instanceID }
    }

    /// Bestmöglicher Fallback für Snapshots, die vor `instanceID`
    /// aufgenommen wurden, und für wiederhergestellte Backups (neue
    /// `instanceID` je Zeile). Unsicher nach externen Umsortierungen.
    /// Original und "nur diese Session"-Ersatz teilen sich den Platz, ohne
    /// Vorlage auch die ID (`nil`): dann entscheidet der Name, und ein
    /// Austausch-Eintrag bekommt nie ersatzweise eine anders benannte Zeile.
    private static func matchByTemplateAndOrderIndex(
        _ entry: TrainingDayContentSnapshot.ExerciseEntry,
        in liveExercises: [Exercise]
    ) -> Exercise? {
        let slot = liveExercises.filter {
            $0.orderIndex == entry.orderIndex && $0.exerciseTemplateID == entry.exerciseTemplateID
        }
        if let named = slot.first(where: { isNamed($0, like: entry) }) { return named }
        return entry.replacesInstanceID == nil ? slot.first : nil
    }
}
#endif
