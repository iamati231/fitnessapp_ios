#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// One executed set of an exercise, logged during a `WorkoutSession`. This is
/// the SACRED HISTORY — it must survive *any* plan-side mutation:
///
///   * Plan-Equipment-Wechsel (DEL-049) → ExerciseLog ueberlebt, weil der
///     Migrator nur archiviert statt zu loeschen.
///   * Manuelles Loeschen einer `Exercise` im DayEditor → ExerciseLog
///     ueberlebt jetzt auch, weil die Backref auf `.nullify` umgestellt ist
///     (DEL-051) UND `exerciseNameSnapshot` plus die Cardio-/TimeBased-
///     Flags als unabhaengige Felder gespeichert sind. Der Log identifiziert
///     sich also auch ohne Live-Exercise-Pointer.
///   * `TrainingDay`/`TrainingPlan` Delete (Cascade) → der Exercise-Pointer
///     wird auch hier nullified, aber Logs bleiben mit ihrem Snapshot voll
///     auswertbar in PR-Detection und Statistik.
///
/// PR-Detection, Trophy-Room, Compound-Trend-Chart usw. lesen IMMER die
/// Snapshot-Felder (`exerciseNameSnapshot`, `exerciseIsCardio`,
/// `exerciseIsTimeBased`) und behandeln die `exercise`-Relationship nur als
/// optionale Convenience-Referenz fuer Plan-Editing.
@Model
public final class ExerciseLog {
    public var date: Date
    public var setIndex: Int
    public var weight: Double
    public var reps: Int
    public var rpe: Double
    public var rir: Float
    public var comment: String?

    /// DEL-051: Snapshot-Identitaet der ausgefuehrten Uebung. Wird beim
    /// `init(...)` aus der uebergebenen `Exercise` gezogen UND kann auf
    /// existierende Logs per Backfill nachgereicht werden. Optional, damit
    /// pre-DEL-051-Bestand ohne Snapshot lightweight migriert werden kann
    /// — PR-Sync fallbacked dann auf `exercise?.name`, solange noch eine
    /// Live-Referenz existiert.
    public var exerciseNameSnapshot: String?
    /// Settings-Epic Phase 6 (EXLIB-07/09): Snapshot der stabilen
    /// `ExerciseTemplate.id`, analog zu `exerciseNameSnapshot`. Wird beim
    /// `init(...)` aus der uebergebenen `Exercise` gezogen. `nil` fuer
    /// Alt-Logs ohne Backfill-Treffer ODER wenn die geloggte `Exercise`
    /// selbst keine aufgeloeste Vorlagen-ID trug (Ad-Hoc ohne Plan-Bezug
    /// gibt es in dieser App nicht — jede `Exercise` stammt von einer
    /// `ExerciseTemplate` — insofern ist `nil` hier ausschliesslich ein
    /// Alt-Daten-Fall). `resolvedExerciseTemplateID` liest snapshot-first.
    public var exerciseTemplateIDSnapshot: UUID?
    /// DEL-051: Snapshot der `Exercise.isCardio`-Flagge. Cardio-Lifts werden
    /// vom `PRDetector` aussortiert, dafuer brauchen wir den Wert auch
    /// nach einem Exercise-Delete.
    public var exerciseIsCardioSnapshot: Bool = false
    /// DEL-051: Snapshot der `Exercise.isTimeBased`-Flagge. Time-based Reps
    /// = Sekunden (Plank etc.) — separater PR-Pfad als Strength-Lifts.
    public var exerciseIsTimeBasedSnapshot: Bool = false

    /// DEL-155: Snapshot des Cardio-Equipments (rawValue) zum Log-Zeitpunkt.
    /// Wird fuer die PR-/Trend-Trennung pro Equipment genutzt und ueberlebt
    /// einen Exercise-Delete (orphan-Resilienz wie die anderen Snapshots).
    /// `nil` = pre-DEL-155-Bestand ODER Strength-Log → `resolvedCardioEquipment`
    /// faellt auf die Live-Exercise bzw. `.none` zurueck.
    public var exerciseCardioEquipmentSnapshot: String? = nil

    /// AI-Running-Coach Phase 1 (docs/superpowers/plans/2026-11-06-ai-running-coach-phase1-implementation.md,
    /// Abschnitt 0): Snapshot von `Exercise.enduranceSportKind` zum
    /// Log-Zeitpunkt, analog `exerciseCardioEquipmentSnapshot`. OHNE diesen
    /// Snapshot waere die geloggte Sportart (Laufen vs. Radfahren) nach
    /// einem Exercise-Delete (DEL-051 `.nullify`-Regel, z.B. durch eine
    /// spaetere Coach-Plananpassung) dauerhaft nicht mehr rekonstruierbar -
    /// `nil` heisst hier immer "unbekannt", NIE "Laufen". Anders als
    /// `exerciseCardioEquipmentSnapshot` wird dieses Feld snapshot-first
    /// gelesen (siehe `resolvedEnduranceSportKind`), nicht live-first: die
    /// gelaufene Sportart ist eine unveraenderliche Tatsache des damaligen
    /// Laufs, kein nachtraeglich korrigierbares Praeferenz-Feld wie das
    /// Equipment.
    public var exerciseEnduranceSportKindSnapshot: String? = nil

    /// Modul-7-Audit: Snapshot von `Exercise.role` (workingSet/warmup/
    /// cooldown) zum Log-Zeitpunkt, analog den uebrigen Exercise-Snapshots.
    /// Ohne diesen Snapshot wuerde ein geloeschtes Warmup/Cooldown nach dem
    /// Delete (DEL-051 `.nullify`-Regel) faelschlich als Arbeitssatz in die
    /// Muskel-Volumen-Auswertung einfliessen (`MuscleSetExtractor`), obwohl
    /// die Rolle zum Logging-Zeitpunkt bekannt war - nur eben nicht
    /// gespeichert wurde. `nil` heisst "unbekannt" (Alt-Log vor diesem Feld
    /// ODER Log ohne Exercise-Bezug), NIE "Arbeitssatz" erraten.
    public var exerciseRoleSnapshot: String? = nil

    /// DEL-058: Distanz in km fuer Cardio-Lifts (Easy Run, Long Run, ...).
    /// Nil fuer Strength + Time-Based. Wird im Workout direkt vom
    /// CardioSetRow ueberschrieben.
    public var distanceKm: Double?

    /// DEL-058: Gesamtdauer in Sekunden fuer Cardio-Lifts. Nil fuer
    /// Strength + Time-Based (TimeBased-Lifts speichern die Hold-Sekunden
    /// in `reps`, weil die Reps-Spalte semantisch dort die Sekunden ist —
    /// DEL-040). `durationSeconds` ist explizit fuer Cardio-Distanz-Pace-
    /// Logging gedacht.
    public var durationSeconds: Int?

    /// DEL-051: Backref auf die Plan-Uebung. `Exercise.logs` hat jetzt
    /// `.nullify` als Delete-Rule, sodass ein Plan-Side Delete die Historie
    /// NICHT mit-loescht (sie ueberlebt als orphan mit Snapshot).
    public var exercise: Exercise?
    /// Nullify rather than cascade — sessions can be deleted without losing logs.
    public var session: WorkoutSession?

    /// P8 Stufe-2: Snapshot von `Exercise.orderIndex` zum Logging-Zeitpunkt.
    /// Einziger Zweck: NACH einem Exercise-Delete (`exercise` wird `nil`,
    /// s. DEL-051 oben) zwei gleichnamige Übungen am selben Tag (z. B.
    /// Bankdrücken als Hauptsatz UND als Finisher) weiterhin
    /// auseinanderzuhalten — `exerciseNameSnapshot`/`exerciseTemplateIDSnapshot`
    /// allein wären für beide identisch. `nil` für Alt-Logs vor diesem Feld;
    /// ein `WorkoutSummaryView`-Leser ohne diesen Wert gruppiert dann
    /// konservativ nur nach Name/Vorlagen-ID (dieselbe, bereits vorher
    /// bestehende Grenze bei fehlendem Snapshot).
    public var exerciseOrderIndexSnapshot: Int?

    public init(
        date: Date = Date(),
        setIndex: Int,
        weight: Double,
        reps: Int,
        rpe: Double = 0.0,
        rir: Float,
        comment: String? = nil,
        exercise: Exercise? = nil,
        session: WorkoutSession? = nil,
        distanceKm: Double? = nil,
        durationSeconds: Int? = nil
    ) {
        self.date = date
        self.setIndex = setIndex
        self.weight = weight
        self.reps = reps
        self.rpe = rpe
        self.rir = rir
        self.comment = comment
        self.exercise = exercise
        self.session = session
        self.distanceKm = distanceKm
        self.durationSeconds = durationSeconds
        // DEL-051: Snapshot-Felder direkt aus der uebergebenen Live-Uebung
        // ziehen. Wenn `exercise == nil` (z.B. ad-hoc-Logs ohne Plan-
        // Verknuepfung) bleiben die Snapshots leer.
        self.exerciseNameSnapshot       = exercise?.customName ?? exercise?.name
        self.exerciseTemplateIDSnapshot = exercise?.exerciseTemplateID
        self.exerciseIsCardioSnapshot   = exercise?.isCardio ?? false
        self.exerciseIsTimeBasedSnapshot = exercise?.isTimeBased ?? false
        self.exerciseOrderIndexSnapshot = exercise?.orderIndex
        // DEL-155: Cardio-Equipment-Snapshot. Nur fuer Cardio-Logs relevant;
        // bei Strength bleibt es nil.
        self.exerciseCardioEquipmentSnapshot = (exercise?.isCardio == true)
            ? exercise?.cardioEquipmentRaw
            : nil
        // AI-Running-Coach Phase 1: Sportart-Snapshot, nur fuer Cardio-Logs
        // relevant, identisches Muster wie der Equipment-Snapshot oben.
        self.exerciseEnduranceSportKindSnapshot = (exercise?.isCardio == true)
            ? exercise?.enduranceSportKindRaw
            : nil
        self.exerciseRoleSnapshot = exercise?.role.rawValue
    }

    // MARK: - DEL-051 Snapshot Accessors

    /// Liest den Namen der ausgefuehrten Uebung, snapshot-first. Faellt nur
    /// dann auf die Live-Exercise zurueck, wenn der Snapshot leer ist (pre-
    /// DEL-051-Bestand vor Backfill).
    public var resolvedExerciseName: String? {
        if let snap = exerciseNameSnapshot, !snap.isEmpty { return ExerciseLegacyNames.canonicalName(for: snap) }
        return (exercise?.customName ?? exercise?.name).map(ExerciseLegacyNames.canonicalName(for:))
    }

    /// Settings-Epic Phase 6 (EXLIB-07/09): stabile Vorlagen-ID, snapshot-
    /// first wie `resolvedExerciseName`. `nil` nur fuer Alt-Logs ohne
    /// Backfill-Treffer (weder Snapshot noch Live-Exercise hatten je eine
    /// ID) — Caller fallen dann auf `resolvedExerciseName` zurueck, exakt
    /// das Verhalten vor dieser Phase.
    public var resolvedExerciseTemplateID: UUID? {
        exerciseTemplateIDSnapshot ?? exercise?.exerciseTemplateID
    }

    /// Cardio-Flag mit Snapshot-first-Auflesung. Pre-DEL-051-Bestand ohne
    /// Snapshot faellt auf die (eventuell noch lebende) Exercise-Referenz
    /// zurueck; nach Exercise-Delete bleibt der Wert vorsichtig `false` =
    /// als Strength-Lift, was im PR-Pfad das richtige Verhalten ist (PR-
    /// Detection laeuft → Log wird ggf. zum PR statt verworfen).
    public var resolvedIsCardio: Bool {
        if exerciseNameSnapshot != nil { return exerciseIsCardioSnapshot }
        return exercise?.isCardio ?? false
    }

    /// Time-based-Flag mit Snapshot-first-Auflesung. Analog zu `resolvedIsCardio`.
    public var resolvedIsTimeBased: Bool {
        if exerciseNameSnapshot != nil { return exerciseIsTimeBasedSnapshot }
        return exercise?.isTimeBased ?? false
    }

    /// AI-Running-Coach Phase 1 (Nachbesserung nach gefundenem Migrations-
    /// Fehler, siehe Abschlussbericht): Sportart-Zugriff.
    ///
    /// Bugfix: der urspruengliche Entwurf kopierte das `exerciseNameSnapshot
    /// != nil`-Verzweigungsmuster von `resolvedIsCardio`/`resolvedIsTimeBased`
    /// - das war hier falsch. `exerciseNameSnapshot` wird seit DEL-051 (lange
    /// vor diesem Feld) fuer JEDEN Log mit `exercise != nil` gesetzt, also
    /// nehmen praktisch ALLE Bestands-Logs den "Snapshot"-Zweig, in dem das
    /// NEUE `exerciseEnduranceSportKindSnapshot` durch die additive
    /// Migration zwangslaeufig `nil` ist (Lightweight Migration fuehrt
    /// `init` nicht erneut aus). Ergebnis waere gewesen: die gesamte
    /// Lauf-Historie VOR diesem Feld erscheint als "unbekannte Sportart",
    /// obwohl die noch lebende `Exercise` die Antwort laengst kennt
    /// (`PlanGenerator`/`ProgramInstantiator` setzen `enduranceSportKind`
    /// bereits seit vor diesem Feld korrekt).
    ///
    /// Korrigierte Regel, unabhaengig von `exerciseNameSnapshot`:
    /// 1. Snapshot gesetzt (`exerciseEnduranceSportKindSnapshot != nil`) ->
    ///    IMMER diesen Wert verwenden, nie die Live-Exercise (die Sportart
    ///    ist eine unveraenderliche Tatsache des damaligen Laufs - eine
    ///    spaetere Aenderung an der Live-Exercise darf einen bereits
    ///    geschnappschussten Log nie umklassifizieren).
    /// 2. Snapshot `nil` (Bestandslog VOR diesem Feld ODER die Exercise
    ///    hatte beim Loggen schlicht keine Sportart gepflegt) -> auf die
    ///    noch lebende `exercise` zurueckfallen, falls vorhanden.
    /// 3. Weder Snapshot noch lebende Exercise verfuegbar -> `nil`
    ///    ("unbekannt"), NIE als Laufen geraten.
    public var resolvedEnduranceSportKind: TrainingTypeKind? {
        if let raw = exerciseEnduranceSportKindSnapshot {
            return TrainingTypeKind(rawValue: raw)
        }
        return exercise?.enduranceSportKind
    }

    /// DEL-155: Cardio-Equipment, LIVE-first. Anders als die anderen
    /// Snapshots wird hier die lebende Exercise-Referenz bevorzugt — der User
    /// editiert das Equipment nachtraeglich im Verlauf auf der Exercise, und
    /// diese Aenderung soll sich sofort in PR-/Trend-Gruppierung
    /// niederschlagen. Nur wenn die Live-Referenz weg ist (orphan-Log),
    /// faellt es auf den Snapshot zurueck. Default `.none`.
    public var resolvedCardioEquipment: CardioEquipment {
        if let exercise { return exercise.cardioEquipment }
        return exerciseCardioEquipmentSnapshot
            .flatMap(CardioEquipment.init(rawValue:)) ?? .none
    }

    /// Modul-7-Audit: Rolle (Working-Set/Warmup/Cooldown), LIVE-first wie
    /// `resolvedCardioEquipment` — der User kann die Rolle einer Plan-Uebung
    /// nachtraeglich aendern, und das soll sich auf bereits geloggte Saetze
    /// auswirken. Nur wenn die Live-Referenz weg ist (orphan-Log), faellt es
    /// auf den beim Loggen gezogenen Schnappschuss zurueck. Ein Log ganz ohne
    /// Snapshot (Alt-Bestand vor diesem Feld) gilt weiterhin konservativ als
    /// Arbeitssatz — vor diesem Feld gab es schlicht keine andere Information.
    public var resolvedIsWorkingSet: Bool {
        if let exercise { return exercise.role == .workingSet }
        guard let raw = exerciseRoleSnapshot else { return true }
        return raw == ExerciseRole.workingSet.rawValue
    }

    // MARK: - DEL-099 Scoring-Convenience
    //
    // Delegiert an `ExerciseScoring` (Core). Wenn die Live-Exercise-Referenz
    // weg ist (gelöschter Plan, orphan-Log), faellt der Score auf 0 — historische
    // Recovery-Stats brauchen die statischen Faktoren und die persistieren wir
    // nicht auf dem Log selbst (waere doppelter State; falls das Bug-Surface
    // wird, ist Snapshot der naechste Schritt).

    /// CNS-Last dieses einzelnen Logs. Cardio + Time-based: Dauer * Faktor.
    /// Strength: Set-Load-Formel mit Gewicht + RIR.
    public var cnsFatigueScore: Double {
        guard let exercise else { return 0.0 }
        if exercise.isCardio || exercise.isTimeBased {
            return ExerciseScoring.timeBasedScore(
                durationSeconds: durationSeconds ?? (exercise.isTimeBased ? reps : 0),
                factor: exercise.cnsDemandFactor
            )
        }
        return ExerciseScoring.strengthCNSScore(
            weightKg: weight,
            rir: rir,
            cnsDemandFactor: exercise.cnsDemandFactor
        )
    }

    /// Lokale-Muskel-Belastung dieses einzelnen Logs. Reps + RIR fliessen
    /// hier staerker rein als bei CNS.
    public var localMuscleDamageScore: Double {
        guard let exercise else { return 0.0 }
        if exercise.isCardio || exercise.isTimeBased {
            return ExerciseScoring.timeBasedScore(
                durationSeconds: durationSeconds ?? (exercise.isTimeBased ? reps : 0),
                factor: exercise.localMuscleDamageFactor
            )
        }
        return ExerciseScoring.strengthMuscleDamageScore(
            reps: reps,
            rir: rir,
            localMuscleDamageFactor: exercise.localMuscleDamageFactor
        )
    }
}
#endif
