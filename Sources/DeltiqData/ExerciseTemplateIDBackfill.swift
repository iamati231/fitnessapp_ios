#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// One-Shot-Migration, die Bestands-
/// `Exercise`/`ExerciseLog`/`PersonalRecordEntry`-Zeilen rueckwirkend mit der
/// stabilen `ExerciseTemplate.id` verknuepft, wo das eindeutig moeglich ist.
///
/// **Warum ueberhaupt noetig:** Vor dieser Phase kopierte der Adopt-Pfad nur
/// den Namen (`Exercise.name`). Ohne diesen Backfill bliebe JEDE Historie,
/// die vor diesem Update entstand, fuer immer `exerciseTemplateID == nil` —
/// nur neu geloggte Saetze waeren vor einem spaeteren Umbenennen geschuetzt.
///
/// **Match-Regel — bewusst konservativ, kein Raten:** Pro Eintrag wird genau
/// dann verknuepft, wenn GENAU EINE `ExerciseTemplate` exakt denselben Namen
/// traegt wie der gespeicherte Namens-Snapshot. Zwei oder mehr Treffer (z.B.
/// eine Custom-Uebung zufaellig gleich benannt wie eine System-Uebung, oder
/// zwei Customs mit identischem Namen) ODER gar kein Treffer lassen die ID
/// bewusst `nil` — es wird NICHT anhand AEHNLICHER Namen geraten, nur bei
/// exaktem UND eindeutigem Treffer verknuepft. Fuer System-Uebungen ist das
/// praktisch immer eindeutig (Namen sind read-only und laut Katalog-Test
/// kollisionsfrei); fuer Custom-Uebungen ist es eindeutig, solange der User
/// zum Zeitpunkt dieser Migration noch keine zwei gleich benannten eigenen
/// Vorlagen besitzt. Unaufloesbare Alt-Eintraege verlieren dadurch keine
/// Daten — sie fallen weiterhin auf den Namens-Snapshot zurueck, exakt das
/// Verhalten vor dieser Phase (siehe `resolvedExerciseTemplateID`-Aufrufer).
///
/// **MUSS NACH `ExerciseNameBackfill.runIfNeeded` laufen** — sonst waeren
/// Fremdsprach-Namens-Snapshots (z.B. "Treadmill" statt "Treadmill") noch
/// nicht auf den DE-Base umgeschrieben und fielen faelschlich als
/// unaufloesbar durch.
///
/// **Idempotent:** Ueberspringt Zeilen, die bereits eine ID tragen; ein
/// `UserDefaults`-Flag (`doneKey`) ueberspringt ab dem naechsten Kaltstart
/// sogar den kompletten Fetch — nach dem ersten erfolgreichen Durchlauf
/// macht `runIfNeeded` gar nichts mehr.
@MainActor
public enum ExerciseTemplateIDBackfill {

    /// v2: heilt einmalig auch Verweise, die ein Restore nach Neuinstallation oder Zuruecksetzen ins Leere gestellt hat
    /// (Review DA-01). Kuenftige Importe rufen `relink` selbst auf.
    static let doneKey = "migration_exercise_template_id_backfill_v2"

    /// Fuehrt den Backfill einmal aus. Returns die Anzahl der verknuepften Zeilen
    /// (Summe ueber alle drei Tables) — nuetzlich fuer Logging/Telemetry.
    @discardableResult
    public static func runIfNeeded(in context: ModelContext, defaults: UserDefaults = .standard) -> Int {
        guard !defaults.bool(forKey: doneKey) else { return 0 }

        // Erst Kollisionen auf den Vorlagen selbst
        // reparieren (siehe Doc dort), bevor ueberhaupt irgendetwas anhand
        // der `id` verknuepft wird — sonst wuerde eine kollidierende ID in
        // genau diesem Lauf noch an eine falsche Uebung verknuepft.
        repairDuplicateTemplateIDsIfNeeded(in: context)

        guard let fixed = relink(in: context) else { return 0 }
        defaults.set(true, forKey: doneKey)
        return fixed
    }

    /// Loest Verweise neu auf, die zu keiner Vorlage gehoeren, und fuellt leere, wo genau eine Vorlage so heisst. Ohne
    /// Flag, weil jeder Import neue solche Zeilen bringen kann: die Katalog-IDs sind je Installation andere. Speichert
    /// nicht. `nil`, wenn es noch keine Vorlagen gibt.
    @discardableResult
    public static func relink(in context: ModelContext) -> Int? {
        let templates = (try? context.fetch(FetchDescriptor<ExerciseTemplate>())) ?? []
        guard !templates.isEmpty else { return nil }

        var templatesByName: [String: [ExerciseTemplate]] = [:]
        for template in templates {
            templatesByName[template.name, default: []].append(template)
        }

        func uniqueMatch(forName name: String) -> UUID? {
            guard let matches = templatesByName[name], matches.count == 1 else { return nil }
            return matches[0].id
        }

        // Konsistenz-Check statt blindem "ueberspringen,
        // wenn schon gesetzt". Eine bereits gesetzte ID, die zu KEINER
        // (noch existierenden) Vorlage mehr gehoert (z.B. weil
        // `LibrarySeeder.deduplicateTemplatesIfNeeded` genau die Vorlage
        // geloescht hat, auf die diese ID zeigte, oder durch eine fruehere
        // ID-Kollision), wird zurueckgesetzt und unten neu aufgeloest statt
        // dauerhaft falsch (oder ins Leere) zu zeigen.
        //
        // Vorher koppelte dieser Check die ID zusaetzlich an
        // den AKTUELLEN Namen (`templatesByName[name]?.contains { $0.id ==
        // id }`) — das genaue Gegenteil dessen, wofuer `exerciseTemplateID`
        // laut eigener Typ-Doku gebaut wurde ("bleibt stabil, auch wenn der
        // User die Vorlage spaeter umbenennt"). Benannte ein User ein
        // bereits adoptiertes Custom-Template um, fand dieser Check beim
        // naechsten App-Start unter dem (eingefrorenen) alten Namens-
        // Snapshot kein Template mehr, setzte die korrekte ID auf `nil` -
        // und der direkt folgende Re-Resolve-Versuch suchte erneut nur nach
        // dem alten Namen, fand also ebenfalls nichts: die ID war dauerhaft
        // und unheilbar verloren. Der Check darf nur fragen, ob IRGENDEINE
        // Vorlage (unter IRGENDEINEM Namen) noch diese ID traegt.
        let templateIDs = Set(templates.map(\.id))
        func isConsistent(id: UUID) -> Bool {
            templateIDs.contains(id)
        }

        var fixed = 0
        // Was sich an den Planzeilen aendert; offene Einheiten ziehen am Ende ihren Stand nach.
        var rowChanges: [(day: TrainingDay, change: TrainingDayContentSnapshot.TemplateIDChange)] = []

        let exercises = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
        for ex in exercises {
            let before = ex.exerciseTemplateID
            defer {
                if ex.exerciseTemplateID != before, let day = ex.day {
                    let change = TrainingDayContentSnapshot.TemplateIDChange(
                        orderIndex: ex.orderIndex, name: ex.name, old: before, new: ex.exerciseTemplateID)
                    rowChanges.append((day: day, change: change))
                }
            }
            if let current = ex.exerciseTemplateID, !isConsistent(id: current) {
                ex.exerciseTemplateID = nil
            }
            guard ex.exerciseTemplateID == nil,
                  let id = uniqueMatch(forName: ex.name)
            else { continue }
            ex.exerciseTemplateID = id
            fixed += 1
        }

        // Logs ohne eigenen Namens-Snapshot (sehr alter, pre-DEL-051-Bestand)
        // bleiben hier unangetastet — `resolvedExerciseTemplateID` faellt in
        // dem Fall ohnehin auf die (jetzt ggf. oben frisch verknuepfte)
        // Live-`exercise`-Referenz zurueck, exakt wie `resolvedExerciseName`.
        let logs = (try? context.fetch(FetchDescriptor<ExerciseLog>())) ?? []
        for log in logs {
            if let current = log.exerciseTemplateIDSnapshot, !isConsistent(id: current) {
                log.exerciseTemplateIDSnapshot = nil
            }
            guard log.exerciseTemplateIDSnapshot == nil, let snap = log.exerciseNameSnapshot else { continue }
            // Hat die Planzeile einen eigenen Namen, steht der im Log und passt zu keiner Vorlage: dann zaehlt die
            // oben verknuepfte Vorlage der Zeile.
            let viaRow = log.exercise?.customName == snap ? log.exercise?.exerciseTemplateID : nil
            guard let id = uniqueMatch(forName: snap) ?? viaRow else { continue }
            log.exerciseTemplateIDSnapshot = id
            fixed += 1
        }

        // WOD-Zeitformat-PRs tragen den WOD-Namen in `exerciseName`, der
        // nie eine `ExerciseTemplate` matcht — `uniqueMatch` liefert dort
        // automatisch `nil`, keine Sonderbehandlung noetig.
        let prEntries = (try? context.fetch(FetchDescriptor<PersonalRecordEntry>())) ?? []
        for entry in prEntries {
            if let current = entry.exerciseTemplateID, !isConsistent(id: current) {
                entry.exerciseTemplateID = nil
            }
            guard entry.exerciseTemplateID == nil,
                  let id = uniqueMatch(forName: entry.exerciseName)
            else { continue }
            entry.exerciseTemplateID = id
            fixed += 1
        }

        updateOpenSessionSnapshots(rowChanges, in: context)
        return fixed
    }

    /// Offene Einheiten finden nach einem Backup-Restore (neue Kennungen) ihre Planzeilen ueber Vorlagen-ID, Platz und
    /// Name wieder (`SessionContentResolver`): ihr gespeicherter Stand folgt den neuen Verweisen. Nutzt nur Beziehungen
    /// zur Einzahl-Seite, damit es auch vor dem Speichern eines Imports greift.
    private static func updateOpenSessionSnapshots(
        _ rowChanges: [(day: TrainingDay, change: TrainingDayContentSnapshot.TemplateIDChange)],
        in context: ModelContext
    ) {
        guard !rowChanges.isEmpty else { return }
        // Im Speicher gefiltert: die Einheiten eines laufenden Imports sind noch nicht gespeichert.
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        for session in sessions where !session.isCompleted {
            guard case .available(let snapshot) = session.contentSnapshotState, let day = session.liveDay,
                  let json = snapshot
                      .relinkingTemplateIDs(rowChanges.filter { $0.day === day }.map { $0.change })?
                      .encodedJSON()
            else { continue }
            session.contentSnapshotJSON = json
        }
    }

    /// Absicherung gegen ein von SwiftData nicht
    /// offiziell dokumentiertes, aber von mehreren Entwicklern berichtetes
    /// Lightweight-Migrations-Risiko: ein neu hinzugefuegtes Property mit
    /// Experession-Default (wie `ExerciseTemplate.id: UUID = UUID()`) MUSS
    /// nicht zwingend pro Bestandszeile einen eigenen, frischen Wert
    /// bekommen — einige Berichte zufolge kann die Migration denselben
    /// einen Default-Wert auf mehrere/alle migrierten Zeilen anwenden.
    ///
    /// Waere das tatsaechlich eingetreten, wuerden PR-/Verlaufs-Gruppierung
    /// (`PRDetector.GroupKey`, `PRHistoryView.TrophyGroupKey`), die rein
    /// nach dem `exerciseTemplateID`-WERT gruppieren, unterschiedliche
    /// Uebungen mit kollidierender ID faelschlich zusammenlegen — ein
    /// stiller Datenfehler, der ohne Gegenmassnahme nie auffallen wuerde.
    ///
    /// Erkennt JEDE `id`, die von 2+ verschiedenen `ExerciseTemplate`-
    /// Objekten geteilt wird (System UND Custom — betrifft beide Scopes
    /// gleichermassen), behaelt sie auf einem Objekt und vergibt den
    /// uebrigen je eine frische, garantiert neue `UUID()`. Laeuft VOR jeder
    /// Namens-Verknuepfung in `runIfNeeded`, damit eine Kollision nie an
    /// eine falsche Uebung durchgereicht wird.
    ///
    /// Kann bereits VOR diesem Fix fehlerhaft gesetzte `exerciseTemplateID`-
    /// Werte auf `Exercise`/`ExerciseLog`/`PersonalRecordEntry` nicht
    /// rueckwirkend heilen (die Zuordnung wurde ja schon getroffen, bevor
    /// die Vorlagen-ID hier korrigiert wird) — dafuer sorgt der separate
    /// Konsistenz-Check in `relink`.
    ///
    /// Idempotent: nach dem ersten Durchlauf ist jede `id` eindeutig, die
    /// Gruppierung findet dann nichts mehr.
    ///
    /// Returns: Anzahl der neu vergebenen IDs.
    @discardableResult
    public static func repairDuplicateTemplateIDsIfNeeded(in context: ModelContext) -> Int {
        let templates = (try? context.fetch(FetchDescriptor<ExerciseTemplate>())) ?? []
        guard templates.count > 1 else { return 0 }

        var byID: [UUID: [ExerciseTemplate]] = [:]
        for template in templates {
            byID[template.id, default: []].append(template)
        }

        var repaired = 0
        for group in byID.values where group.count > 1 {
            for duplicate in group.dropFirst() {
                duplicate.id = UUID()
                repaired += 1
            }
        }
        return repaired
    }
}
#endif
