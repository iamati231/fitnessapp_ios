import Foundation
import DeltiqCore
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Schedules + cancels recurring local notifications fuer Wasser- und Mess-
/// Reminder. Cross-platform-safe: auf Plattformen ohne
/// `UserNotifications` (Linux/Windows-Tests) sind alle Methoden no-ops.
///
/// **Spam-Schutz**: Vor jedem `schedule…` wird `removePending…` fuer die
/// gleiche Identifier-Praefix-Range gerufen, damit Settings-Toggle-Spam
/// nicht 500 Duplicate-Trigger im System hinterlaesst (User's Tipp).
///
/// **Identifier-Schema**:
///   - `water.NN` (00..23) — Stuendliche Slots, gefiltert nach Frequenz.
///   - `measurement.weekly` — wochentaeglicher Termin via Calendar-Trigger.
///
/// **Payload-Konvention**: `userInfo["reminder_type"]` enthaelt entweder
/// `"water"` oder `"measurement"`. AppDelegate's UNUC-Delegate liest das
/// fuer's NotificationRouter-Routing.
public enum ReminderScheduler {

    // MARK: - Payload-Keys

    public static let reminderTypeKey = "reminder_type"
    public static let waterPayload = "water"
    public static let measurementPayload = "measurement"

    // MARK: - Serialisierung (Audit-Fund #250)

    /// `schedule*`/`cancel*` teilen sich pro Reminder-Art denselben System-
    /// Zustand ueber mehrere echte `await`-Punkte (Autorisierungs-Check,
    /// Pending-Abfrage, `center.add()`). Ohne Serialisierung kann ein
    /// schnelles Settings-Doppel-Toggle zwei Aufrufe interleaven und einen
    /// System-Zustand hinterlassen, der nicht mehr zum zuletzt gesetzten
    /// Toggle passt. Dieser Actor erzwingt strikte Aufrufreihenfolge pro Art
    /// (schedule UND cancel laufen durch dieselbe Queue) — ueber denselben
    /// geteilten `SerialTaskQueue`-Helper wie `RestTimerActivityController.
    /// enqueue()`/`TimedWorkoutActivityController.enqueue()`, hier als Actor
    /// statt `@MainActor`-Property, weil `ReminderScheduler` von beliebigen,
    /// nicht zwingend MainActor-gebundenen Contexts aus aufgerufen wird.
    actor CallQueue {
        private var tail: Task<Void, Never>?

        func run(_ operation: @escaping @Sendable () async -> Void) async {
            await SerialTaskQueue.chain(&tail, operation).value
        }
    }

    private static let waterQueue = CallQueue()
    private static let measurementQueue = CallQueue()
    /// Gleiches Audit-Fund-#250-Muster wie oben: `scheduleRestTimerEnd`/
    /// `cancelRestTimerEnd` teilen sich den `restTimerIdentifier`-Zustand ueber
    /// mehrere `await`-Punkte. Ein schnelles "Pause gesetzt" direkt gefolgt
    /// von "Rest geskippt" aus zwei getrennten `Task{}`-Bloecken kann sonst
    /// interleaven und entweder ein verwaistes "Pause vorbei"-Signal oder
    /// gar keins hinterlassen.
    private static let restTimerQueue = CallQueue()

    // MARK: - Water reminders

    /// Schedules Wasser-Reminder im Bereich 08:00–20:00 alle `intervalHours`
    /// Stunden (z.B. 2 → 08:00/10:00/12:00/14:00/16:00/18:00/20:00).
    /// Wiederholend ueber `UNCalendarNotificationTrigger` mit repeats=true.
    /// Title/Body kommen lokalisiert vom Caller (siehe `scheduleRestTimerEnd`),
    /// weil dieses Modul kein eigenes String-Catalog-Bundle hat.
    public static func scheduleWaterReminders(everyHours intervalHours: Int, title: String, body: String) async {
        await waterQueue.run {
            await scheduleWaterRemindersBody(everyHours: intervalHours, title: title, body: body)
        }
    }

    public static func cancelWaterReminders() async {
        await waterQueue.run {
            await cancelWaterRemindersBody()
        }
    }

    private static func scheduleWaterRemindersBody(everyHours intervalHours: Int, title: String, body: String) async {
        #if canImport(UserNotifications)
        guard await isAuthorized() else { return }

        await cancelWaterRemindersBody()

        guard intervalHours > 0 else { return }
        let center = UNUserNotificationCenter.current()

        for hour in stride(from: 8, through: 20, by: intervalHours) {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.userInfo = [reminderTypeKey: waterPayload]

            var components = DateComponents()
            components.hour = hour
            components.minute = 0
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            let request = UNNotificationRequest(
                identifier: "water.\(String(format: "%02d", hour))",
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
        #endif
    }

    private static func cancelWaterRemindersBody() async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let waterIDs = pending
            .map(\.identifier)
            .filter { $0.hasPrefix("water.") }
        center.removePendingNotificationRequests(withIdentifiers: waterIDs)
        #endif
    }

    // MARK: - Measurement reminder

    /// Schedules genau einen wochentaeglichen Mess-Reminder.
    ///
    /// - Parameters:
    ///   - weekday: 1=Sonntag, 2=Montag, ..., 7=Samstag (Apple-Convention)
    ///   - hour:    0..23
    ///   - minute:  0..59
    ///
    /// Title/Body kommen lokalisiert vom Caller (siehe `scheduleRestTimerEnd`),
    /// weil dieses Modul kein eigenes String-Catalog-Bundle hat.
    public static func scheduleMeasurementReminder(weekday: Int, hour: Int, minute: Int, title: String, body: String) async {
        await measurementQueue.run {
            await scheduleMeasurementReminderBody(weekday: weekday, hour: hour, minute: minute, title: title, body: body)
        }
    }

    public static func cancelMeasurementReminder() async {
        await measurementQueue.run {
            await cancelMeasurementReminderBody()
        }
    }

    private static func scheduleMeasurementReminderBody(weekday: Int, hour: Int, minute: Int, title: String, body: String) async {
        #if canImport(UserNotifications)
        guard await isAuthorized() else { return }
        await cancelMeasurementReminderBody()

        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = [reminderTypeKey: measurementPayload]

        var components = DateComponents()
        components.weekday = weekday
        components.hour = hour
        components.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(
            identifier: "measurement.weekly",
            content: content,
            trigger: trigger
        )
        try? await center.add(request)
        #endif
    }

    private static func cancelMeasurementReminderBody() async {
        #if canImport(UserNotifications)
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["measurement.weekly"])
        #endif
    }

    // MARK: - DEL-204 Rest-Timer-Ende (Background-Feedback)

    /// Identifier des einen Rest-Timer-Slots. Es läuft immer maximal ein
    /// Pausen-Timer (DEL-044-Invariante) — ein fester Identifier genügt
    /// und macht das Cancel trivial.
    private static let restTimerIdentifier = "rest.timer.end"

    /// Plant die "Pause vorbei"-Notification für das Timer-Ende.
    ///
    /// In-App übernimmt die RestTimerBar Sound + Haptik; diese Notification
    /// ist NUR für den Background-Fall (Handy gesperrt / andere App) — der
    /// AppDelegate unterdrückt sie im Vordergrund explizit. Title/Body
    /// kommen lokalisiert vom Caller, weil dieses Modul kein eigenes
    /// String-Catalog-Bundle hat.
    /// Duenner Wrapper: serialisiert ueber `restTimerQueue` (siehe dortiger
    /// Kommentar), die eigentliche Arbeit steckt in `scheduleRestTimerEndBody`.
    public static func scheduleRestTimerEnd(
        after seconds: Int,
        title: String,
        body: String
    ) async {
        await restTimerQueue.run {
            await scheduleRestTimerEndBody(after: seconds, title: title, body: body)
        }
    }

    private static func scheduleRestTimerEndBody(
        after seconds: Int,
        title: String,
        body: String
    ) async {
        #if canImport(UserNotifications)
        guard seconds > 0 else { return }
        // Review TR1-15: noch nie gefragt - jetzt fragen. Die Zeit der Rueckfrage zaehlt zur Pause.
        let remaining = seconds - Int(await requestIfUndetermined())
        guard remaining > 0, await isAuthorized() else { return }
        await cancelRestTimerEndBody()

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: TimeInterval(remaining),
            repeats: false
        )
        let request = UNNotificationRequest(
            identifier: restTimerIdentifier,
            content: content,
            trigger: trigger
        )
        try? await UNUserNotificationCenter.current().add(request)
        #endif
    }

    /// Räumt die geplante Rest-Timer-Notification ab — sowohl pending
    /// (Timer wurde geskippt/neu gestartet) als auch delivered (Timer lief
    /// im Background ab, User kommt zurück → Banner soll nicht im
    /// Notification-Center gammeln). Duenner Wrapper: serialisiert ueber
    /// `restTimerQueue`, siehe `scheduleRestTimerEnd`.
    public static func cancelRestTimerEnd() async {
        await restTimerQueue.run {
            await cancelRestTimerEndBody()
        }
    }

    private static func cancelRestTimerEndBody() async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [restTimerIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [restTimerIdentifier])
        #endif
    }

    /// True wenn die Notification-Identifier zum Rest-Timer gehört —
    /// der AppDelegate nutzt das, um Foreground-Banner zu unterdrücken
    /// (In-App-Feedback übernimmt dann die RestTimerBar).
    public static func isRestTimerNotification(identifier: String) -> Bool {
        identifier == restTimerIdentifier
    }

    // MARK: - Zeitformate: EMOM Hintergrund-Signal (README 2.9, Phase 4)

    /// Identifier-Praefix fuer die EMOM-Minutentrigger (`emom.minute.01` ...).
    private static let emomIdentifierPrefix = "emom.minute."

    /// Modul-1-Audit (P2): iOS' Pending-Notification-Limit ist 64 pro App,
    /// geteilt mit Wasser-/Mess-/Rest-Timer-Remindern. Deutlich darunter
    /// bleiben, statt das System bei sehr langen EMOMs ausreizen.
    private static let maxScheduledEMOMSignals = 60

    /// Review-Fund (Live-Activity-Pause-Feature, Task 3): `TimedWorkoutPlayerView.
    /// EMOMPlayerView.handleIntentCommand` ruft bei `.pause` `cancelEMOMSignals()` und
    /// bei `.resume` (ueber `scheduleBackgroundSignals`) `scheduleEMOMSignals(...)` aus
    /// ZWEI GETRENNTEN, nicht verschachtelten `Task { ... }`-Bloecken auf - ein
    /// schnelles Pause-dann-Resume (oder umgekehrt) kann diese ohne Serialisierung
    /// interleaven lassen und einen System-Zustand hinterlassen, der nicht mehr zum
    /// zuletzt getippten Knopf passt (z.B. der Cancel-Task des Pause-Tipps laeuft NACH
    /// dem Schedule-Task des danach getippten Resume und loescht dessen frisch
    /// geplante Trigger fuer den Rest des Laufs). Exakt dasselbe Problem wie
    /// Audit-Fund #250 oben bei Wasser-/Mess-Remindern, deshalb dieselbe Loesung:
    /// eigene `CallQueue`, public Funktionen sind nur noch duenne Wrapper darum.
    private static let emomQueue = CallQueue()

    /// Plant EIN Signal pro Minutenwechsel im Voraus, inklusive Abschluss-
    /// Signal fuer die letzte Minute.
    ///
    /// Anders als `scheduleRestTimerEnd` (ein einzelner, bei jedem Reset neu
    /// gesetzter Slot) braucht EMOM ALLE `totalMinutes` Trigger auf einmal:
    /// `Timer.publish` im Player pausiert, sobald die App backgrounded wird,
    /// es gibt also keine Gelegenheit, waehrend des Trainings neu zu planen.
    /// In-App uebernehmen TimerSoundPlayer + Haptik das Feedback; diese
    /// Notifications sind NUR fuers Background-/Lock-Screen-Feedback -
    /// der AppDelegate unterdrueckt sie im Vordergrund (kein Doppel-Feedback,
    /// gleiche Logik wie beim Rest-Timer).
    ///
    /// Die Signale haengen am START des Laufs, nicht an "jetzt" (`EMOMSignalSchedule`):
    /// Wer mitten im Lauf neu plant (Tab-Rueckkehr, "Training fortsetzen"), gibt die
    /// schon verstrichene Zeit mit - sonst verschoeben sich alle Signale um sie.
    ///
    /// - Parameters:
    ///   - totalMinutes: Gesamtzahl EMOM-Minuten (== Rundenanzahl).
    ///   - elapsedSeconds: Seit dem Start verstrichene Sekunden (0 beim Start).
    ///   - minuteTitle: Titel fuer jeden Minutenwechsel VOR der letzten Minute.
    ///   - minuteBodyFormat: lokalisiertes Format mit einem `%lld`-Platzhalter
    ///     fuer die kommende Minutennummer (z.B. "Minute %lld beginnt").
    ///   - finishTitle/finishBody: Text fuer den letzten Trigger (EMOM komplett).
    /// Duenner Wrapper: serialisiert ueber `emomQueue` (siehe dortiger Kommentar),
    /// die eigentliche Arbeit steckt in `scheduleEMOMSignalsBody`.
    public static func scheduleEMOMSignals(
        totalMinutes: Int,
        elapsedSeconds: Int = 0,
        minuteTitle: String,
        minuteBodyFormat: String,
        finishTitle: String,
        finishBody: String
    ) async {
        await emomQueue.run {
            await scheduleEMOMSignalsBody(
                totalMinutes: totalMinutes,
                elapsedSeconds: elapsedSeconds,
                minuteTitle: minuteTitle,
                minuteBodyFormat: minuteBodyFormat,
                finishTitle: finishTitle,
                finishBody: finishBody
            )
        }
    }

    private static func scheduleEMOMSignalsBody(
        totalMinutes: Int,
        elapsedSeconds: Int,
        minuteTitle: String,
        minuteBodyFormat: String,
        finishTitle: String,
        finishBody: String
    ) async {
        #if canImport(UserNotifications)
        guard totalMinutes > 0 else { return }
        let waited = Int(await requestIfUndetermined())
        guard await isAuthorized() else { return }
        // Ruft die BODY-Funktion direkt, nicht die oeffentliche
        // `cancelEMOMSignals()` - letztere wuerde selbst wieder `emomQueue.run(...)`
        // aufrufen und auf das Ende DIESES, gerade laufenden Aufrufs warten
        // (`tail` zeigt in diesem Moment noch auf die eigene Task) - ein
        // garantierter Deadlock. Genau das gleiche Prinzip wie
        // `scheduleWaterRemindersBody`s Aufruf von `cancelWaterRemindersBody()`
        // oben.
        await cancelEMOMSignalsBody()

        let center = UNUserNotificationCenter.current()
        let allSignals = EMOMSignalSchedule.signals(totalMinutes: totalMinutes, elapsedSeconds: elapsedSeconds + waited)
        let signals = EMOMSignalSchedule.capped(allSignals, to: maxScheduledEMOMSignals)
        for signal in signals {
            let content = UNMutableNotificationContent()
            content.title = signal.isFinal ? finishTitle : minuteTitle
            content.body = signal.isFinal ? finishBody : String(format: minuteBodyFormat, signal.minute + 1)
            content.sound = .default
            content.interruptionLevel = .timeSensitive

            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: TimeInterval(signal.delaySeconds),
                repeats: false
            )
            let request = UNNotificationRequest(
                identifier: "\(emomIdentifierPrefix)\(String(format: "%02d", signal.minute))",
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
        #endif
    }

    /// Raeumt alle geplanten UND bereits zugestellten EMOM-Trigger ab -
    /// analog zu `cancelRestTimerEnd`. Muss in JEDEM Pfad laufen, der die
    /// EMOM-Session beendet/verlaesst (Finish, Discard, Zurueck-Chevron),
    /// sonst poppen spaeter Banner fuer eine laengst verlassene Session auf.
    ///
    /// Duenner Wrapper: serialisiert ueber `emomQueue` (siehe dortiger Kommentar),
    /// damit ein schnelles Pause/Resume dieses Cancel nicht mit dem Schedule aus
    /// `scheduleEMOMSignals` interleaven laesst.
    public static func cancelEMOMSignals() async {
        await emomQueue.run {
            await cancelEMOMSignalsBody()
        }
    }

    private static func cancelEMOMSignalsBody() async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        // Geplante UND schon zugestellte getrennt abfragen: Eine zugestellte
        // Benachrichtigung steht nicht mehr in der Liste der geplanten, ihre Kennung
        // laesst sich daraus also nicht ableiten - die Banner blieben sonst in der
        // Mitteilungszentrale liegen.
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        let pendingIDs = pending.map(\.identifier).filter { $0.hasPrefix(emomIdentifierPrefix) }
        let deliveredIDs = delivered.map(\.request.identifier).filter { $0.hasPrefix(emomIdentifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pendingIDs)
        center.removeDeliveredNotifications(withIdentifiers: deliveredIDs)
        #endif
    }

    /// True wenn die Notification-Identifier zu einem EMOM-Minutentrigger
    /// gehoert - der AppDelegate nutzt das, um Foreground-Banner zu
    /// unterdruecken (In-App-Feedback uebernimmt dann TimerSoundPlayer).
    public static func isEMOMNotification(identifier: String) -> Bool {
        identifier.hasPrefix(emomIdentifierPrefix)
    }

    // MARK: - Zeitformate: Zirkel-Pause und Intervall-Abschnitte (Review TR1-04)

    /// Ein vorab geplantes Signal eines Zeit-Trainings.
    public struct TimerSignal: Equatable, Sendable {
        public let delaySeconds: Int
        public let title: String
        public let body: String

        public init(delaySeconds: Int, title: String, body: String) {
            self.delaySeconds = delaySeconds
            self.title = title
            self.body = body
        }
    }

    private static let timerSignalPrefix = "timer.signal."
    private static let timerSignalQueue = CallQueue()

    /// Ersetzt alle geplanten Signale durch `signals`; leer = nur aufraeumen. Gleiche Rolle wie
    /// `scheduleEMOMSignals`: Rueckfall, wenn das Hintergrund-Audio nicht laeuft.
    public static func scheduleTimerSignals(_ signals: [TimerSignal]) async {
        await timerSignalQueue.run {
            await scheduleTimerSignalsBody(signals)
        }
    }

    public static func cancelTimerSignals() async {
        await timerSignalQueue.run {
            await cancelTimerSignalsBody()
        }
    }

    private static func scheduleTimerSignalsBody(_ signals: [TimerSignal]) async {
        #if canImport(UserNotifications)
        await cancelTimerSignalsBody()
        guard !signals.isEmpty else { return }
        let waited = Int(await requestIfUndetermined())
        guard await isAuthorized() else { return }

        let center = UNUserNotificationCenter.current()
        for (index, signal) in signals.enumerated() {
            let delay = signal.delaySeconds - waited
            guard delay > 0 else { continue }
            let content = UNMutableNotificationContent()
            content.title = signal.title
            content.body = signal.body
            content.sound = .default
            content.interruptionLevel = .timeSensitive

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(delay), repeats: false)
            let request = UNNotificationRequest(
                identifier: "\(timerSignalPrefix)\(String(format: "%02d", index))",
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
        #endif
    }

    private static func cancelTimerSignalsBody() async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(timerSignalPrefix) }
        )
        center.removeDeliveredNotifications(
            withIdentifiers: delivered.map(\.request.identifier).filter { $0.hasPrefix(timerSignalPrefix) }
        )
        #endif
    }

    /// Fuer die Unterdrueckung im Vordergrund (AppDelegate), wie beim EMOM.
    public static func isTimerSignalNotification(identifier: String) -> Bool {
        identifier.hasPrefix(timerSignalPrefix)
    }

    // MARK: - Helpers

    /// Review TR1-15: wer die Frage im Onboarding uebersprungen hat, wird beim ersten Signal eines Timers
    /// gefragt. Gibt zurueck, wie viele Sekunden die Rueckfrage offen war.
    private static func requestIfUndetermined() async -> TimeInterval {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return 0 }
        let asked = Date()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        return Date().timeIntervalSince(asked)
        #else
        return 0
        #endif
    }

    /// Checkt aktuelle Authorization-Status. Reminder-Scheduling nur wenn
    /// `authorized | provisional | ephemeral` — sonst silenter no-op.
    private static func isAuthorized() async -> Bool {
        #if canImport(UserNotifications)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
        #else
        return false
        #endif
    }

    /// Debug-Helper: zaehlt aktuelle pending Reminder-Slots. Settings-View
    /// kann das zeigen ("X Reminder aktiv") als Sanity-Feedback.
    public static func pendingReminderCount() async -> Int {
        #if canImport(UserNotifications)
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return pending
            .filter { $0.identifier.hasPrefix("water.") || $0.identifier == "measurement.weekly" }
            .count
        #else
        return 0
        #endif
    }
}
