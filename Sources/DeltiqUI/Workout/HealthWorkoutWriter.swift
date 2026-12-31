#if canImport(SwiftData) && canImport(SwiftUI) && canImport(UIKit)
import Foundation
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth

/// Bruecke zwischen den SwiftData-Sessions, der reinen Planungslogik in Core
/// (`HealthWorkoutPlanner`) und der HealthKit-Schicht. Lebt in `DeltiqUI`,
/// weil nur dieses Modul Data, Core und Health zugleich kennt (`DeltiqHealth`
/// haengt bewusst nicht von Core ab).
///
/// Gemeinsam genutzt vom Schreiben nach jedem beendeten Training
/// (`pushLive`) und vom Export frueherer Trainings
/// (`WorkoutHealthExportService`) — beide fragen dieselbe Entscheidungsfunktion.
@MainActor
enum HealthWorkoutWriter {

    /// `pushLive` ist bewusst nicht-blockierend (siehe dort) - das
    /// oeffnet ein Fenster, in dem `session.healthKitExportedAt` noch `nil`
    /// ist, obwohl ein Live-Schreiben fuer genau diese Session schon laeuft.
    /// Ohne diesen Zusatz-Guard haelt `WorkoutHealthExportService.prepare()`
    /// (Export frueherer Trainings) die Session in diesem Fenster faelschlich
    /// fuer noch-nie-exportiert und schreibt sie EIN ZWEITES Mal nach Health -
    /// ein doppelter Eintrag. Schluessel ist `startTime`, derselbe natuerliche
    /// Schluessel wie ueberall sonst in dieser Datei-Familie.
    private static var pendingLiveExportStartTimes: Set<Date> = []

    static func isPendingLiveExport(startTime: Date) -> Bool {
        pendingLiveExportStartTimes.contains(startTime)
    }

    /// Wert-Snapshot einer Session fuer den Planer. SYNCHRON, ohne Suspension:
    /// nach einem `await` darf kein SwiftData-Modell mehr angefasst werden (die
    /// Session kann inzwischen geloescht sein), daher wird hier alles gelesen,
    /// was spaeter gebraucht wird.
    static func candidate(for session: WorkoutSession) -> HealthWorkoutCandidate {
        let logs: [HealthWorkoutLogInput] = session.loggedSets.map { log in
            let storedName = log.resolvedExerciseName ?? ""
            // Fremdsprachige Snapshots (EN/TR, vor dem Namens-Backfill) auf den
            // DE-Basisnamen zurueckfuehren, sonst fielen sie auf `mixedCardio`.
            let name = ExerciseNameLookup.canonicalBaseName(forStoredName: storedName) ?? storedName
            let isCardio = log.resolvedIsCardio
            return HealthWorkoutLogInput(
                exerciseName: name,
                isCardio: isCardio,
                distanceKm: log.distanceKm,
                durationSeconds: log.durationSeconds,
                equipment: isCardio ? log.resolvedCardioEquipment : .none
            )
        }

        // Zeitformate haben nie Logs; nur der (noch vorhandene) Tag verraet, ob
        // es ein reiner Cardio-Tag war.
        let dayIsAllCardio: Bool? = session.liveDay.map { day in
            let active = day.activeExercises
            let working = active.filter { $0.role == .workingSet }
            let relevant = working.isEmpty ? active : working
            return !relevant.isEmpty && relevant.allSatisfy { $0.isCardio }
        }

        return HealthWorkoutCandidate(
            startTime: session.startTime,
            endTime: session.endTime,
            durationMinutes: session.durationMinutes,
            isCompleted: session.isCompleted,
            isRestDay: session.isRestDay,
            isImported: session.importSourceName != nil || session.healthKitSampleUUID != nil,
            hasExportMarker: session.healthKitExportedAt != nil,
            hasTimeFormat: session.timeFormatSnapshot != nil,
            dayIsAllCardio: dayIsAllCardio,
            logs: logs,
            totalSets: session.totalSets,
            totalVolumeKg: session.totalVolumeKg,
            exactDurationSeconds: session.exactDurationSeconds,
            exerciseNames: exerciseNames(for: session)
        )
    }

    /// Namen der Uebungen eines Trainings in der Reihenfolge, in der sie gemacht
    /// wurden — fuer die Liste im Health-Eintrag eines Krafttrainings, ohne Saetze,
    /// Wiederholungen und Gewichte. SYNCHRON wie `candidate(for:)`.
    ///
    /// - Mit Saetzen: die Uebungen der geloggten Saetze. Reihenfolge nach dem
    ///   Zeitpunkt des Satzes, dann nach der Plan-Reihenfolge (nachgetragene Saetze
    ///   tragen oft denselben Zeitstempel), dann nach der Satznummer. Eine noch
    ///   vorhandene Uebung liefert ihren Anzeigenamen (auch einen selbst
    ///   vergebenen), sonst wird der gespeicherte Name in die aktuelle Sprache
    ///   aufgeloest.
    /// - Zeitformate (AMRAP, EMOM, Auf Zeit, Zirkel) haben nie Saetze: dann die
    ///   Arbeits-Uebungen des Tages, falls er noch existiert.
    static func exerciseNames(for session: WorkoutSession) -> [String] {
        var names: [String] = []
        var seen = Set<String>()
        func add(_ name: String?) {
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seen.insert(name).inserted
            else { return }
            names.append(name)
        }

        let logs = session.loggedSets
        if !logs.isEmpty {
            let ordered = logs.sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                let lhsOrder = lhs.exercise?.orderIndex ?? Int.max
                let rhsOrder = rhs.exercise?.orderIndex ?? Int.max
                if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
                return lhs.setIndex < rhs.setIndex
            }
            for log in ordered {
                add(log.exercise?.displayName
                    ?? log.resolvedExerciseName.map { Exercise.resolvedDisplayName(forStoredName: $0) })
            }
            return names
        }

        if let day = session.liveDay {
            let active = day.activeExercises
            let working = active.filter { $0.role == .workingSet }
            for exercise in (working.isEmpty ? active : working).sorted(by: { $0.orderIndex < $1.orderIndex }) {
                add(exercise.displayName)
            }
        }
        return names
    }

    /// Die Beschriftungen der eigenen Felder in Health in der aktuellen
    /// App-Sprache: Health zeigt sie als Schluessel woertlich an, daher kurze Texte
    /// statt eines Paketnamens.
    static func metadataLabels() -> HealthWorkoutMetadataLabels {
        HealthWorkoutMetadataLabels(
            exercises: String(localized: "settings.healthWrite.meta.exercises", bundle: .module),
            sets: String(localized: "settings.healthWrite.meta.sets", bundle: .module),
            volumeKg: String(localized: "settings.healthWrite.meta.volume", bundle: .module),
            distanceKm: String(localized: "settings.healthWrite.meta.distance", bundle: .module),
            averagePace: String(localized: "settings.healthWrite.meta.pace", bundle: .module)
        )
    }

    static func kind(for activity: HealthWorkoutActivity) -> HealthWorkoutKind {
        switch activity {
        case .strength:    return .strengthTraining
        case .running:     return .running
        case .walking:     return .walking
        case .cycling:     return .cycling
        case .mixedCardio: return .mixedCardio
        }
    }

    static func draft(from plan: HealthWorkoutPlan) -> HealthWorkoutDraft {
        HealthWorkoutDraft(
            kind: kind(for: plan.activity),
            startDate: plan.start,
            endDate: plan.end,
            isIndoor: plan.isIndoor,
            sampleDistanceKm: plan.distanceKm,
            totalDistanceKm: plan.totalDistanceKm,
            averagePaceMinPerKm: plan.averagePaceMinPerKm,
            totalSets: plan.totalSets,
            totalVolumeKg: plan.totalVolumeKg,
            exerciseNames: plan.exerciseNames,
            metadataLabels: metadataLabels()
        )
    }

    /// Schreibt ein soeben beendetes Training nach Apple Health — gemaess den
    /// Schaltern (Kraft/Cardio), der Klassifikation und der Trainings-
    /// Berechtigung (die der Service beim Schreiben frisch prueft). Vorher der
    /// Abgleich mit den in Health sichtbaren Workouts wie beim Export: Die Uhr
    /// kann dasselbe Training schon eingetragen haben (Review TR3-16).
    /// Gesperrtes iPhone (ein Intervall-Lauf endet von selbst bei dunklem
    /// Bildschirm): Lesen geht nicht, Schreiben puffert Health, also wird ohne
    /// Abgleich geschrieben. Bei anderen Abfragefehlern wird nichts geschrieben;
    /// ohne Marker holt der Export es nach (ein Doppel ist schwerer zu beheben
    /// als eine Luecke).
    ///
    /// Best-effort und still, wie bisher: Der Aufrufer (Abschluss-Flow,
    /// Navigation zur Zusammenfassung) wird nie blockiert. Alles aus der Session
    /// liest `candidate(for:)` SYNCHRON als Wert; der `Task` fasst sie nicht mehr
    /// an (nur ueber den Start-Zeitpunkt wird sie fuer den Marker neu gesucht).
    ///
    /// Nach BESTAETIGTEM Schreiben (`.written`) bekommt die Session den
    /// Export-Marker: Eine spaeter im Verlauf geaenderte Dauer oder Startzeit
    /// fuehrt dann beim Export frueherer Trainings nicht zu einem zweiten Eintrag
    /// in Health (der alte bleibt, wie er live geschrieben wurde). Bei
    /// `.unverified`, Fehlern oder fehlender Berechtigung bleibt der Marker aus —
    /// der Export gleicht solche Trainings mit Health ab.
    static func pushLive(session: WorkoutSession, healthKit: HealthKitController, context: ModelContext) {
        let snapshot = Self.candidate(for: session)
        let prefs = HealthWritePreferences.load()
        let decision = HealthWorkoutPlanner.decide(
            snapshot,
            enabledCategories: prefs.enabledCategories,
            now: Date()
        )
        guard case .write = decision, let range = HealthWorkoutPlanner.queryRange(for: [snapshot]) else { return }
        let startTime = snapshot.startTime
        pendingLiveExportStartTimes.insert(startTime)
        Task {
            defer { pendingLiveExportStartTimes.remove(startTime) }
            let windows: [HealthWorkoutWindow]
            do {
                windows = try await healthKit.fetchWorkoutWindows(from: range.start, to: range.end)
            } catch HealthKitError.databaseInaccessible {
                windows = []
            } catch {
                return
            }
            guard case .write(let plan) = HealthWorkoutPlanner.decide(
                      snapshot,
                      enabledCategories: prefs.enabledCategories,
                      existingWindows: windows.map { (start: $0.startDate, end: $0.endDate) },
                      ownWindows: windows.filter { $0.isOwnSource }.map { (start: $0.startDate, end: $0.endDate) },
                      now: Date()
                  )
            else { return }
            let outcome = try? await healthKit.saveWorkout(Self.draft(from: plan))
            guard case .written? = outcome else { return }
            WorkoutHealthExportService.markExported(startTime: startTime, in: context)
            try? context.save()
        }
    }
}
#endif
