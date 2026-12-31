#if canImport(SwiftData) && canImport(UIKit)
import Foundation
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth

/// Importiert Lauf-/Rad-Workouts, die eine ANDERE App (z.B. Adidas Running,
/// Strava) nach Apple Health geschrieben hat, als neue `WorkoutSession` +
/// `ExerciseLog`. Lebt bewusst in `DeltiqUI`, weil das das einzige Modul
/// ist, das sowohl `DeltiqHealth` (fuer die HealthKit-Query) als auch
/// `DeltiqData`/SwiftData (fuer die Persistenz) referenziert —
/// `DeltiqHealth` selbst kennt SwiftData gar nicht.
///
/// **Kein Anchor-Query, keine Persistenz eines "letzter Sync"-Cursors**: bei
/// den ueblichen Datenmengen einer Einzelnutzer-App ist ein voller Re-Scan
/// bei jedem Sync (App-Start bzw. manueller Button) unproblematisch, und die
/// beiden Dedup-Schluessel unten (siehe `syncExternalWorkouts`) machen ihn
/// idempotent. Ein Anchor-Query waere eine reine Effizienz-Optimierung fuer
/// spaeter, kein Korrektheits-Fix.
@MainActor
public enum ExternalWorkoutImportService {

    /// Holt externe Workouts aus HealthKit, verwirft bereits importierte
    /// (per `healthKitSampleUUID`) und solche, die zeitlich schon mit einer
    /// bestehenden Session ueberlappen (z.B. manuell nacherfasst), und legt
    /// fuer den Rest automatisch eine neue `WorkoutSession` an. Best-effort —
    /// wirft nie, gibt aber `false` zurueck, wenn Health oder der Bestand nicht
    /// gelesen oder nicht gespeichert werden konnte. Einen Lesefehler in Health
    /// zeigt die Einstellung ueber `healthKit.workoutImportFailed`.
    /// Audit-Fix (Modul (e)): der abschliessende `context.save()` wird jetzt
    /// abgefangen statt mit `try?` stillschweigend verschluckt zu werden —
    /// ohne das blieben frisch eingefuegte Sessions/Exercises/Logs bei einem
    /// Save-Fehlschlag bis zum naechsten App-Neustart unbemerkt im
    /// `ModelContext` haengen. `@discardableResult`, da bisherige Aufrufer
    /// (RootView, SettingsDataConnectionsView) das Ergebnis nicht auswerten
    /// muessen — der Rueckgabewert steht fuer kuenftige Fehleranzeige bereit.
    @discardableResult
    public static func syncExternalWorkouts(
        healthKit: HealthKitController,
        context: ModelContext
    ) async -> Bool {
        let samples: [ExternalWorkoutSample]
        do {
            samples = try await healthKit.fetchExternalWorkouts(since: nil)
        } catch {
            print("[ExternalWorkoutImportService] Health nicht lesbar: \(error)")
            return false
        }
        guard !samples.isEmpty else { return true }

        // Scheitert eine Abfrage, ist nicht bekannt, was schon da ist: nichts anlegen, sonst doppelt (Review TR3-12).
        let existing: [WorkoutSession]
        let open: [WorkoutSession]
        do {
            existing = try context.fetch(FetchDescriptor<WorkoutSession>(
                predicate: #Predicate<WorkoutSession> { $0.isCompleted == true && $0.isRestDay == false }
            ))
            open = try context.fetch(FetchDescriptor<WorkoutSession>(
                predicate: #Predicate<WorkoutSession> { $0.isCompleted == false && $0.isRestDay == false }
            ))
        } catch {
            print("[ExternalWorkoutImportService] Bestand nicht lesbar, Import abgebrochen: \(error)")
            return false
        }

        // Geloeschte gelten als bekannt, sonst kaemen sie bei jedem Start wieder (Review TR3-02).
        let deletedIDs = DeletedHealthWorkouts.all()
        var knownUUIDs = Set(existing.compactMap(\.healthKitSampleUUID)).union(deletedIDs)
        var sessionsByUUID: [String: WorkoutSession] = [:]
        for session in existing {
            if let uuid = session.healthKitSampleUUID, sessionsByUUID[uuid] == nil {
                sessionsByUUID[uuid] = session
            }
        }
        // `var`, nicht `let`: muss um jede in DIESEM Sync-Lauf neu eingefuegte
        // Session wachsen. Sonst wuerden zwei verschiedene HK-Samples fuer
        // dasselbe reale Event (z.B. ein Lauf, den sowohl Adidas Running ALS
        // AUCH Strava getrackt und mit unterschiedlicher UUID nach HealthKit
        // geschrieben haben) im selben Durchlauf beide durchrutschen — der
        // Overlap-Check saehe fuer das zweite Sample immer noch nur den
        // DB-Stand von vor dem Sync, nicht die Session aus dem ersten Sample.
        var existingWindows = existing.map { (start: $0.startTime, end: $0.endTime) }
        // Auch offene Einheiten zaehlen (Review TR3-03). Uebersprungenes kommt beim naechsten Lauf wieder zur Pruefung,
        // wird also importiert, falls die offene Einheit verworfen wird.
        let now = Date()
        existingWindows += open.map { ExternalWorkoutDedup.openSessionWindow(start: $0.startTime, now: now) }
        // Auch die zweite Kopie eines geloeschten Laufs (andere App, andere Kennung) nicht neu anlegen.
        existingWindows += ExternalWorkoutDedup.deletedWindows(
            among: samples.map { (id: $0.hkUUID, start: $0.startDate, end: $0.endDate) }, deletedIDs: deletedIDs
        )

        for sample in samples {
            guard !knownUUIDs.contains(sample.hkUUID) else {
                if let session = sessionsByUUID[sample.hkUUID] {
                    correctDuration(of: session, from: sample)
                    backfillEnduranceSportKindIfNeeded(session, from: sample)
                }
                continue
            }
            let overlaps = ExternalWorkoutDedup.overlapsExisting(
                sampleStart: sample.startDate,
                sampleEnd: sample.endDate,
                existingWindows: existingWindows
            )
            guard !overlaps else { continue }
            insertSession(for: sample, in: context)
            knownUUIDs.insert(sample.hkUUID)
            existingWindows.append((start: sample.startDate, end: sample.endDate))
        }

        do {
            try context.save()
            return true
        } catch {
            print("[ExternalWorkoutImportService] context.save() fehlgeschlagen nach \(samples.count) Sample(s): \(error)")
            return false
        }
    }

    /// Bereits importierte, noch UNVERAENDERTE Einheit auf die richtige Laufzeit
    /// bringen: Fruehere Versionen speicherten Beginn bis Ende (mit Pausen, auf die
    /// naechste Sekunde gerundet). Eine im Verlauf geaenderte Dauer bleibt
    /// (`ExternalWorkoutDuration.correctedSeconds`); Beginn und Ende der Einheit
    /// bleiben immer.
    private static func correctDuration(of session: WorkoutSession, from sample: ExternalWorkoutSample) {
        // Billige Vorpruefung zuerst: Die Saetze (eine Abfrage je Einheit) werden nur
        // geladen, wenn sich ueberhaupt etwas aendern koennte.
        guard ExternalWorkoutDuration.mayNeedCorrection(
            storedMinutes: session.durationMinutes,
            start: session.startTime,
            end: session.endTime,
            activeSeconds: sample.activeDurationSeconds
        ) else { return }
        // Nur die vom Import angelegte Einheit: genau ein Cardio-Eintrag mit Zeit.
        guard session.logs.count == 1,
              let log = session.logs.first,
              let stored = log.durationSeconds,
              let corrected = ExternalWorkoutDuration.correctedSeconds(
                  storedSeconds: stored,
                  storedMinutes: session.durationMinutes,
                  start: session.startTime,
                  end: session.endTime,
                  activeSeconds: sample.activeDurationSeconds
              )
        else { return }
        log.durationSeconds = corrected
        session.durationMinutes = corrected / 60
    }

    /// Name der Bibliotheks-Vorlage je Aktivitaet — exakt die bestehenden
    /// Cardio-Eintraege aus `ExerciseLibraryData`, keine neuen Namen.
    private static func templateName(for activity: ExternalWorkoutActivityType) -> String {
        switch activity {
        case .running: return "Outdoor Run"
        case .cycling: return "Outdoor Cycling"
        }
    }

    /// Bugfix (AI-Running-Coach Phase 1, siehe Ticket "0.0 km vor Coaching-
    /// Beginn"): `activityType` ist beim Import bereits bekannt und muss auf
    /// `Exercise.enduranceSportKind` landen — sonst bleibt JEDER importierte
    /// Lauf/Rad-Workout fuer `CardioHistoryExtractor` auf Dauer "Sportart
    /// unklar" (Ambiguous), nie "Laufen", egal wie viel echte Laufhistorie
    /// vorliegt.
    static func sportKind(for activity: ExternalWorkoutActivityType) -> TrainingTypeKind {
        switch activity {
        case .running: return .running
        case .cycling: return .cycling
        }
    }

    /// Migrations-Backfill fuer Sessions, die VOR diesem Fix importiert
    /// wurden: deren `Exercise.enduranceSportKind` ist dauerhaft `nil`, weil
    /// `insertSession` (Erstimport) es nie gesetzt hat. Jeder erneute Sync
    /// liefert `sample.activityType` fuer dieselbe HealthKit-UUID erneut —
    /// hier nachtragen statt eine fehlende Sportart zu erraten. Idempotent
    /// (`enduranceSportKind == nil`-Guard), ruehrt bereits klassifizierte
    /// Exercises nie an.
    static func backfillEnduranceSportKindIfNeeded(_ session: WorkoutSession, from sample: ExternalWorkoutSample) {
        guard let exercise = session.logs.first?.exercise,
              exercise.isCardio,
              exercise.enduranceSportKind == nil
        else { return }
        exercise.enduranceSportKind = sportKind(for: sample.activityType)
    }

    static func insertSession(for sample: ExternalWorkoutSample, in context: ModelContext) {
        let name = templateName(for: sample.activityType)
        let template = try? context.fetch(FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate<ExerciseTemplate> { $0.name == name }
        )).first

        // Freistehende Exercise ohne Tag/Plan — gleiches `day: nil`-Muster
        // wie bei CSV-importierten Sessions (DataImportService.importWorkouts),
        // die ebenfalls ohne day_id auskommen.
        let exercise = Exercise(
            name: name,
            sets: 1,
            orderIndex: 0,
            isCardio: true,
            isCompound: template?.isSystemCompound ?? false,
            systemicFatigueFactor: template?.systemicFatigueFactor ?? 0.35,
            localMuscleDamageFactor: template?.localMuscleDamageFactor ?? 0.35,
            cnsDemandFactor: template?.cnsDemandFactor ?? 0.25,
            axialLoadFactor: template?.axialLoadFactor ?? 0.20,
            technicalComplexityFactor: template?.technicalComplexityFactor ?? 0.30,
            recoveryClass: template?.recoveryClass ?? .medium,
            primaryMuscle: template?.primaryMuscle,
            equipment: template?.equipment,
            day: nil
        )
        exercise.enduranceSportKind = sportKind(for: sample.activityType)
        context.insert(exercise)

        // Die Laufzeit der Quell-App (aktive Zeit ohne Pausen), abgerundet; Beginn
        // und Ende bleiben die des Health-Eintrags.
        let durationSeconds = ExternalWorkoutDuration.seconds(
            start: sample.startDate,
            end: sample.endDate,
            activeSeconds: sample.activeDurationSeconds
        )
        let session = WorkoutSession(
            startTime: sample.startDate,
            endTime: sample.endDate,
            durationMinutes: durationSeconds / 60,
            exerciseCount: 1,
            totalSets: 1,
            totalVolumeKg: 0.0,
            isCompleted: true,
            isAdHoc: true,
            importSourceName: sample.sourceName,
            healthKitSampleUUID: sample.hkUUID
        )
        context.insert(session)

        let log = ExerciseLog(
            date: sample.startDate,
            setIndex: 0,
            weight: 0,
            reps: 0,
            rir: 0,
            exercise: exercise,
            session: session,
            distanceKm: sample.distanceKm,
            durationSeconds: durationSeconds
        )
        context.insert(log)
    }
}
#endif
