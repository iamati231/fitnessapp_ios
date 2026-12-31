import Foundation
import Observation

/// `@MainActor`-bound `@Observable` facade over `HealthKitService` — this is what
/// SwiftUI views read via `@Environment(HealthKitController.self)`.
///
/// Cross-platform by design: on Windows (no HealthKit) every method is a no-op and
/// `isAvailable` reports `false`. On iOS the methods proxy to the actor service.
/// This keeps the UI layer free of `#if canImport(HealthKit)` litter — views just
/// branch on `isAvailable` / `authorizationStatus`.
///
/// **Thread model**: all observable mutations happen on the main actor (so SwiftUI
/// reads are safe). Heavy lifting lives in the underlying `HealthKitService` actor.
@MainActor
@Observable
public final class HealthKitController {

    public private(set) var authorizationStatus: HealthKitAuthorizationStatus = .unavailable
    /// Write status of the Trainings type + distance type (see
    /// `WorkoutWriteAuthorization`). UI display only — the actual write gate
    /// reads the status fresh inside `HealthKitService.saveWorkout`.
    public private(set) var workoutWriteAuthorization: WorkoutWriteAuthorization = .unavailable
    public private(set) var isAvailable: Bool = false
    /// Settings-Epic Phase 4 (docs/SETTINGS_UX_AUDIT.md, Befund SV-F13):
    /// persistiert ueber `UserDefaults`, damit der Zeitstempel einen
    /// Kaltstart ueberlebt — vorher rein In-Memory, verschwand nach jedem
    /// Neustart und wirkte dann wie "noch nie synchronisiert", obwohl laengst
    /// erfolgreich geschrieben wurde. Wird AUSSCHLIESSLICH ueber
    /// `markSyncSucceeded()` gesetzt — nie bei einem blossen Zugriffsdialog,
    /// Versuch oder Fehler (siehe dortige Call-Sites in `saveMeasurement`/
    /// `saveWorkout`: beide setzen das erst NACH einem nachweislich
    /// erfolgreichen Schreibvorgang).
    public private(set) var lastSyncDate: Date?
    public private(set) var lastError: (any Error)?
    /// The last write of a measurement failed; cleared by the next one that succeeds. The measurement screen says so.
    public private(set) var measurementWriteFailed = false
    /// The last read of other apps' workouts failed, which is not the same as finding none. The settings say so.
    public private(set) var workoutImportFailed = false

    /// `internal` statt `private`, damit `HealthKitControllerLastSyncTests`
    /// (`@testable import`) denselben Key verwendet statt ihn zu duplizieren.
    static let lastSyncDateDefaultsKey = "healthkit_last_sync_date"
    private let userDefaults: UserDefaults

    #if canImport(HealthKit)
    private let service: HealthKitService?
    #endif

    /// `userDefaults` ist injizierbar (Vorbild: `ReminderPreferences.load(from:)`)
    /// — Produktionscode nutzt immer die Vorgabe `.standard`, Tests isolieren
    /// sich ueber eine eigene Suite statt `UserDefaults.standard` zu beruehren.
    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.lastSyncDate = userDefaults.object(forKey: Self.lastSyncDateDefaultsKey) as? Date
        #if canImport(HealthKit)
        if let s = try? HealthKitService() {
            self.service = s
            self.isAvailable = true
            self.authorizationStatus = .notDetermined
            self.workoutWriteAuthorization = WorkoutWriteAuthorization(
                workout: .notDetermined, distance: .notDetermined
            )
        } else {
            self.service = nil
        }
        #endif
    }

    /// Einzige Schreibstelle fuer `lastSyncDate` — haelt In-Memory-Wert
    /// (fuer `@Observable`-Updates) und `UserDefaults` (fuer den naechsten
    /// Kaltstart) synchron.
    private func markSyncSucceeded() {
        let now = Date()
        lastSyncDate = now
        userDefaults.set(now, forKey: Self.lastSyncDateDefaultsKey)
    }

    // MARK: Authorization

    /// Pulls the current write-side authorization status from HealthKit. Cheap to call
    /// — view code can run this on `.task` without worrying about cost.
    public func refreshAuthorizationStatus() async {
        #if canImport(HealthKit)
        await refreshAllStatuses()
        #endif
    }

    #if canImport(HealthKit)
    /// Weight proxy + workout/distance write status in one go, so a request
    /// from any entry point leaves every status row current.
    private func refreshAllStatuses() async {
        guard let service else { return }
        authorizationStatus = await service.currentAuthorizationStatus()
        workoutWriteAuthorization = await service.currentWorkoutWriteAuthorization()
    }
    #endif

    /// Triggers the native HealthKit permission sheet. After the user responds,
    /// `authorizationStatus` reflects the new state.
    public func requestAuthorization() async {
        #if canImport(HealthKit)
        guard let service else { return }
        do {
            try await service.requestAuthorization()
            lastError = nil
        } catch {
            lastError = error
        }
        await refreshAllStatuses()
        #endif
    }

    /// User-initiated, incremental request for the Trainings write permission
    /// (+ walking/running distance when `includeDistance`). Needed because the
    /// connect rows only show while the weight status is `.notDetermined`, so
    /// users who connected Apple Health before workouts joined the request
    /// would never see that dialog. Always re-reads the status afterwards (a
    /// returning request says nothing about what the user granted); when
    /// nothing is left to ask — including a Trainings type iOS already counts
    /// as asked — no sheet appears and the status is unchanged.
    @discardableResult
    public func requestWorkoutWriteAuthorization(includeDistance: Bool) async -> WorkoutWriteAuthorization {
        #if canImport(HealthKit)
        guard let service else { return workoutWriteAuthorization }
        do {
            try await service.requestWorkoutWriteAuthorization(includeDistance: includeDistance)
            lastError = nil
        } catch {
            lastError = error
        }
        await refreshAllStatuses()
        return workoutWriteAuthorization
        #else
        return workoutWriteAuthorization
        #endif
    }

    /// Request for reading other apps' workouts (e.g. Adidas Running). The
    /// Trainings type is always requested for write AND read together, and only
    /// while iOS would still show a sheet — see
    /// `HealthKitService.requestWorkoutReadAuthorization`. Errors land in
    /// `lastError`; the write-side status is re-read afterwards, but there is
    /// nothing to reflect for reading, since HealthKit never discloses
    /// read-grant/deny.
    public func requestWorkoutReadAuthorization() async {
        #if canImport(HealthKit)
        guard let service else { return }
        do {
            try await service.requestWorkoutReadAuthorization()
            lastError = nil
        } catch {
            lastError = error
        }
        await refreshAllStatuses()
        #endif
    }

    // MARK: Reads

    /// Latest body-mass sample, in kg. Returns `nil` when HealthKit isn't authorized
    /// or has no data — never throws (errors land in `lastError`). Does NOT gate on
    /// `authorizationStatus` (that only reflects the WRITE-side status — see
    /// `HealthKitAuthorizationStatus` — and would incorrectly block this read even
    /// when weight-read was separately granted; same reasoning as `fetchExternalWorkouts`).
    public func latestWeightKg() async -> Double? {
        #if canImport(HealthKit)
        guard let service else { return nil }
        do {
            return try await service.latestWeight()?.weightKg
        } catch {
            lastError = error
            return nil
        }
        #else
        return nil
        #endif
    }

    /// Letzter Ruhepuls aus HealthKit, in BPM. Identische
    /// nil-on-failure-Semantik wie die Body-Composition-Reader. Fehler
    /// landen in `lastError`, der Caller kriegt nil — die UI rendert dann
    /// "—" als Card-Wert. Gated nicht auf `authorizationStatus` — siehe
    /// `latestWeightKg`.
    public func latestRestingHeartRateBPM() async -> Double? {
        #if canImport(HealthKit)
        guard let service else { return nil }
        do {
            return try await service.latestRestingHeartRateBPM()
        } catch {
            lastError = error
            return nil
        }
        #else
        return nil
        #endif
    }

    /// Heutige Schritte aus HealthKit (cumulative sum
    /// von startOfDay bis jetzt). nil-on-failure. Gated nicht auf
    /// `authorizationStatus` — siehe `latestWeightKg`.
    public func stepCountToday() async -> Double? {
        #if canImport(HealthKit)
        guard let service else { return nil }
        do {
            return try await service.stepCountToday()
        } catch {
            lastError = error
            return nil
        }
        #else
        return nil
        #endif
    }

    /// Schritte je Tag ohne heute; leer bei Fehlern oder ohne Freigabe.
    /// Löst keinen Berechtigungsdialog aus.
    public func dailyStepCounts(lastDays days: Int) async -> [Double] {
        #if canImport(HealthKit)
        guard let service else { return [] }
        do {
            return try await service.dailyStepCounts(lastDays: days)
        } catch {
            lastError = error
            return []
        }
        #else
        return []
        #endif
    }

    /// Aggregate pull used by the onboarding HealthKit-step. Fetches DOB, sex,
    /// height, and weight in parallel. Returns `OnboardingHealthSnapshot.empty`
    /// when HealthKit is unavailable — caller checks individual optionals and
    /// falls back to manual entry per field. Gated nicht auf `authorizationStatus`
    /// — siehe `latestWeightKg`.
    public func loadOnboardingSnapshot() async -> OnboardingHealthSnapshot {
        #if canImport(HealthKit)
        guard let service else {
            return .empty
        }

        async let dob = service.dateOfBirth()
        async let sexHK = service.biologicalSex()
        async let height: Double? = {
            do { return try await service.latestHeightCm() } catch { return nil }
        }()
        async let weight: Double? = {
            do { return try await service.latestWeight()?.weightKg } catch { return nil }
        }()

        let mappedSex: BiologicalSex
        switch await sexHK {
        case .male:    mappedSex = .male
        case .female:  mappedSex = .female
        case .other:   mappedSex = .other
        case .notSet:  mappedSex = .notSet
        @unknown default: mappedSex = .notSet
        }

        return OnboardingHealthSnapshot(
            dateOfBirth: await dob,
            sex: mappedSex,
            heightCm: await height,
            weightKg: await weight
        )
        #else
        return .empty
        #endif
    }

    /// Pulls running/cycling workouts written by OTHER apps since `since`
    /// (all-time when `nil`). THROWS when the query fails, so the import does not
    /// take a failure for "nothing to import" (`workoutImportFailed`, the error
    /// also lands in `lastError`). Does NOT gate
    /// on `authorizationStatus` (that only reflects the WRITE-side status —
    /// see `HealthKitAuthorizationStatus` — and would incorrectly block this
    /// read even when workout-read was separately granted).
    public func fetchExternalWorkouts(since: Date?) async throws -> [ExternalWorkoutSample] {
        #if canImport(HealthKit)
        guard let service else { return [] }
        do {
            let samples = try await service.fetchExternalWorkouts(since: since)
            workoutImportFailed = false
            return samples
        } catch {
            lastError = error
            workoutImportFailed = true
            throw error
        }
        #else
        return []
        #endif
    }

    // MARK: Writes

    /// Best-effort write of a complete body-composition snapshot. Each metric is
    /// written independently — if body-fat fails (e.g., user revoked sharing for
    /// that type only), weight may still go through. Errors accumulate into
    /// `lastError` and set `measurementWriteFailed`, but don't propagate out.
    ///
    /// Pass nil for `bodyFatPct` / `fatFreeMassKg` to skip those writes (use when
    /// the user only entered weight). Pass nil for `weightKg` when the weight came
    /// from Apple Health unchanged, so an old value does not become a new one.
    public func saveMeasurement(
        weightKg: Double?,
        bodyFatPct: Double?,
        fatFreeMassKg: Double?,
        date: Date
    ) async {
        #if canImport(HealthKit)
        guard let service, weightKg != nil || bodyFatPct != nil || fatFreeMassKg != nil else { return }
        // The cached status may never have been read since launch; a write would then be skipped silently.
        await refreshAllStatuses()
        guard authorizationStatus == .sharingAuthorized else { return }
        var firstError: (any Error)?

        if let weight = weightKg {
            do { try await service.saveWeight(weight, on: date) }
            catch { firstError = firstError ?? error }
        }
        if let bf = bodyFatPct {
            do { try await service.saveBodyFatPercent(bf, on: date) }
            catch { firstError = firstError ?? error }
        }
        if let ffm = fatFreeMassKg {
            do { try await service.saveLeanBodyMass(ffm, on: date) }
            catch { firstError = firstError ?? error }
        }

        measurementWriteFailed = firstError != nil
        if let firstError {
            lastError = firstError
        } else {
            markSyncSucceeded()
            lastError = nil
        }
        #endif
    }

    /// Removes what the app wrote to Apple Health for the measurement taken at `date`; returns what was there.
    @discardableResult
    public func deleteMeasurement(date: Date) async -> Set<HealthBodyMetric> {
        var removed: Set<HealthBodyMetric> = []
        #if canImport(HealthKit)
        guard let service else { return removed }
        await refreshAllStatuses()
        guard authorizationStatus == .sharingAuthorized else { return removed }
        for metric in HealthBodyMetric.allCases {
            do {
                if try await service.deleteOwnSample(metric, at: date) { removed.insert(metric) }
            } catch {
                lastError = error
                measurementWriteFailed = true
            }
        }
        #endif
        return removed
    }

    /// After an edit: rewrites only the values the app itself had stored there, so editing adds no new entries.
    public func replaceMeasurement(weightKg: Double, bodyFatPct: Double?, fatFreeMassKg: Double?, date: Date) async {
        let removed = await deleteMeasurement(date: date)
        // Koerperfett und Magermasse gehoeren zusammen: lehnt Health nach einem Tippfehler einen der beiden ab,
        // traegt die Korrektur wieder beide ein.
        let composition = removed.contains(.bodyFat) || removed.contains(.leanMass)
        await saveMeasurement(
            weightKg: removed.contains(.weight) ? weightKg : nil,
            bodyFatPct: composition ? bodyFatPct : nil,
            fatFreeMassKg: composition ? fatFreeMassKg : nil,
            date: date)
    }

    /// Time windows of all workouts visible to this app in `[start, end]` (own
    /// and, with the read permission, other apps'). THROWS instead of
    /// returning `[]` on failure: the history export must not mistake a failed
    /// query (locked device) for "nothing there" and write duplicates. Which
    /// workouts are visible depends on permissions HealthKit does not disclose
    /// — see `HealthKitService.fetchWorkoutWindows`.
    public func fetchWorkoutWindows(from start: Date, to end: Date) async throws -> [HealthWorkoutWindow] {
        #if canImport(HealthKit)
        guard let service else { throw HealthKitError.unavailable }
        return try await service.fetchWorkoutWindows(from: start, to: end)
        #else
        throw HealthKitError.unavailable
        #endif
    }

    /// Writes one finished workout. Throws (`HealthKitError`) so the caller can
    /// tell a missing permission, a locked device and a rejected workout
    /// apart; `lastError`/`lastSyncDate` are kept up to date as before. The
    /// write gate is the Trainings permission read fresh in the service — NOT
    /// the weight proxy `authorizationStatus`.
    @discardableResult
    public func saveWorkout(_ draft: HealthWorkoutDraft) async throws -> HealthWorkoutWriteOutcome {
        #if canImport(HealthKit)
        guard let service else { throw HealthKitError.unavailable }
        do {
            let outcome = try await service.saveWorkout(draft)
            if Self.countsAsConfirmedSync(outcome) {
                markSyncSucceeded()
            }
            lastError = nil
            return outcome
        } catch {
            lastError = error
            throw error
        }
        #else
        throw HealthKitError.unavailable
        #endif
    }

    /// `.unverified` (siehe `HealthWorkoutWriteOutcome`-Doc) ist per
    /// Definition NICHT "nachweislich erfolgreich" — `lastSyncDate` darf dafuer
    /// nicht gesetzt werden, sonst zeigt Settings/Measurement faelschlich
    /// "gerade synchronisiert", obwohl der Workout evtl. gar nicht in Health
    /// gelandet ist. `HealthWorkoutWriter.pushLive`/`WorkoutHealthExportService.push`
    /// behandeln dieselbe Unterscheidung bereits korrekt; `saveWorkout` war die
    /// einzige Stelle, die sie ignorierte.
    nonisolated static func countsAsConfirmedSync(_ outcome: HealthWorkoutWriteOutcome) -> Bool {
        if case .written = outcome { return true }
        return false
    }
}
