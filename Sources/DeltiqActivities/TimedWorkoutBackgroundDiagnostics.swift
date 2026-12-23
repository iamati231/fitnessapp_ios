import Foundation
import os.log

/// P0 Laufzeit-Instrumentation: Issue #379 (Live Activity bleibt bei
/// automatischen Minuten-/Phasenuebergaengen im Hintergrund stehen).
/// Temporaer auch in Release/TestFlight aktiv (DEBUG-Gate entfernt), um den
/// Freeze auf einem echten gesperrten Geraet nachzuvollziehen - danach
/// wieder hinter `#if DEBUG` zuruecknehmen.
/// Keine personenbezogenen Trainingsdaten: nur Zaehlwerte, Zeitstempel, Flags.
///
/// Zweck: der Fehler tritt nur bei gesperrtem Bildschirm ueber mehrere
/// Minuten auf - niemand kann dabei Console.app live mitlesen. Die Kette
/// Tick -> resyncMinuteState -> sync -> apply protokolliert deshalb in einen
/// Ringpuffer, der auf Platte landet und sich nach dem Repro per Share-Sheet
/// exportieren laesst (siehe `StrengthProgressDiagnostics`, gleiches Muster).
public enum TimedWorkoutBackgroundDiagnostics {

    static let logger = Logger(
        subsystem: "com.deltiq.Deltiq",
        category: "TimedWorkoutBgP0"
    )

    struct DiagEvent: Codable {
        let ts: Double
        let kind: String
        let detail: String
    }

    private static let bufferQueue = DispatchQueue(
        label: "com.deltiq.diag.timedworkoutbg.buffer",
        qos: .utility
    )
    // nonisolated(unsafe): written only from bufferQueue, which serialises access.
    nonisolated(unsafe) private static var _buffer: [DiagEvent] = []
    private static let maxEvents = 2000

    public static var diagnosticsFileURL: URL? {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("timed_workout_bg_p0_diag.json")
    }

    private static func record(kind: String, detail: String) {
        let event = DiagEvent(ts: Date().timeIntervalSince1970, kind: kind, detail: detail)
        bufferQueue.async {
            if _buffer.count >= maxEvents { _buffer.removeFirst(500) }
            _buffer.append(event)
            if _buffer.count % 50 == 0 { flushToDisk() }
        }
    }

    public static func triggerExport() {
        bufferQueue.async { flushToDisk() }
    }

    private static func flushToDisk() {
        // Called on bufferQueue.
        guard let url = diagnosticsFileURL, let data = try? JSONEncoder().encode(_buffer) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Typed helpers (no personal data)

    /// Heartbeat: beweist, ob der Sekundentakt im Hintergrund wirklich
    /// weiterlaeuft (die Grundannahme hinter der Audio-Keep-Alive-Architektur)
    /// oder irgendwann stillsteht. Throttling liegt beim Aufrufer.
    public static func recordTick(minute: Int, isPastCap: Bool) {
        logger.debug("tick minute=\(minute) isPastCap=\(isPastCap)")
        record(kind: "tick", detail: "minute=\(minute) isPastCap=\(isPastCap)")
    }

    public static func recordMinuteTransition(from: Int, to: Int, liveTone: Bool, backgroundedSinceResync: Bool) {
        logger.info("minuteTransition \(from)->\(to) liveTone=\(liveTone) backgrounded=\(backgroundedSinceResync)")
        record(
            kind: "minuteTransition",
            detail: "from=\(from) to=\(to) liveTone=\(liveTone) backgrounded=\(backgroundedSinceResync)"
        )
    }

    public static func recordSync(tokenMatches: Bool, audioWanted: Bool, audioRunning: Bool, contentChanged: Bool, resend: Bool) {
        logger.info("sync tokenMatches=\(tokenMatches) audioWanted=\(audioWanted) audioRunning=\(audioRunning) changed=\(contentChanged) resend=\(resend)")
        record(
            kind: "sync",
            detail: "tokenMatches=\(tokenMatches) audioWanted=\(audioWanted) audioRunning=\(audioRunning) changed=\(contentChanged) resend=\(resend)"
        )
    }

    public static func recordApply(branch: String) {
        logger.info("apply branch=\(branch)")
        record(kind: "apply", detail: "branch=\(branch)")
    }

    public static func recordApplyError(_ message: String) {
        logger.error("apply error=\(message)")
        record(kind: "applyError", detail: message)
    }
}
