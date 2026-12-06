/// P0 Laufzeit-Instrumentation: Strength & Muscle Freeze-Untersuchung.
/// Nur in DEBUG-Builds aktiv — kein Overhead in Release.
/// Keine personenbezogenen Trainingsdaten: nur Zählwerte, Laufzeiten, IDs.
#if DEBUG
#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import Foundation
import os.log
import os.signpost

@available(iOS 17.0, *)
enum StrengthProgressDiagnostics {

    // MARK: - OSLog

    static let logger = Logger(
        subsystem: "com.deltiq.Deltiq",
        category: "StrengthProgressP0"
    )
    static let signposter = OSSignposter(
        subsystem: "com.deltiq.Deltiq",
        category: "StrengthProgressP0"
    )

    // MARK: - Correlation counter

    // nonisolated(unsafe): written only from main thread (SwiftUI body/tap)
    // and from bufferQueue; both serialise their own access path.
    nonisolated(unsafe) private static var _navCount: UInt64 = 0
    static func nextNavID() -> UInt64 {
        _navCount &+= 1
        return _navCount
    }

    // MARK: - Persistent ring buffer

    struct DiagEvent: Codable {
        let ts: Double      // Date().timeIntervalSince1970
        let kind: String
        let navID: UInt64
        let detail: String  // only counts/timings, never names or weights
    }

    private static let bufferQueue = DispatchQueue(
        label: "com.deltiq.diag.buffer",
        qos: .utility
    )
    nonisolated(unsafe) private static var _buffer: [DiagEvent] = []
    private static let maxEvents = 2000

    static var diagnosticsFileURL: URL? {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("strength_p0_diag.json")
    }

    // MARK: - Recording

    static func record(kind: String, navID: UInt64 = 0, detail: String = "") {
        let event = DiagEvent(
            ts: Date().timeIntervalSince1970,
            kind: kind,
            navID: navID,
            detail: detail
        )
        bufferQueue.async {
            if _buffer.count >= maxEvents { _buffer.removeFirst(500) }
            _buffer.append(event)
            if _buffer.count % 100 == 0 { flushToDisk() }
        }
    }

    // Call on app launch to restore prior session events.
    static func loadFromDisk() {
        bufferQueue.async {
            guard let url = diagnosticsFileURL,
                  let data = try? Data(contentsOf: url),
                  let events = try? JSONDecoder().decode([DiagEvent].self, from: data)
            else { return }
            let tail = Array(events.suffix(maxEvents / 2))
            _buffer = tail
            logger.info("P0 Diagnostics: restored \(tail.count) events from prior session")
        }
    }

    // Write to disk immediately (call from onDisappear or export trigger).
    static func triggerExport() {
        bufferQueue.async { flushToDisk() }
    }

    private static func flushToDisk() {
        // Called on bufferQueue
        guard let url = diagnosticsFileURL,
              let data = try? JSONEncoder().encode(_buffer)
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Typed helpers (no personal data)

    static func recordNavPush(navID: UInt64, logCount: Int) {
        logger.info("▶ push navID=\(navID) logCount=\(logCount)")
        record(kind: "navPush", navID: navID, detail: "logCount=\(logCount)")
    }

    static func recordNavPop(navID: UInt64) {
        logger.info("◀ pop navID=\(navID)")
        record(kind: "navPop", navID: navID)
    }

    static func recordBodyRender(viewName: String, navID: UInt64, renderCount: Int) {
        logger.debug("\(viewName) render#\(renderCount) navID=\(navID)")
        record(kind: "render.\(viewName)", navID: navID, detail: "#\(renderCount)")
    }

    static func recordHashCost(ns: UInt64, logCount: Int) {
        logger.debug("SelectedExerciseDetail.hash logCount=\(logCount) ns=\(ns)")
        record(kind: "hash", detail: "logCount=\(logCount) ns=\(ns)")
    }

    static func recordEqualCost(ns: UInt64, logCount: Int) {
        logger.debug("SelectedExerciseDetail.== logCount=\(logCount) ns=\(ns)")
        record(kind: "equal", detail: "logCount=\(logCount) ns=\(ns)")
    }

    static func recordScheduleRefresh(sessionCount: Int) {
        logger.info("scheduleRefresh sessionCount=\(sessionCount)")
        record(kind: "scheduleRefresh", detail: "sessions=\(sessionCount)")
    }

    static func recordRefreshDone(logCount: Int, durationMs: Int) {
        logger.info("refreshDone logCount=\(logCount) ms=\(durationMs)")
        record(kind: "refreshDone", detail: "logCount=\(logCount) ms=\(durationMs)")
    }

    static func recordFilteredLogs(count: Int, navID: UInt64) {
        logger.debug("filteredLogs count=\(count) navID=\(navID)")
        record(kind: "filteredLogs", navID: navID, detail: "count=\(count)")
    }

    static func recordCompute(label: String, navID: UInt64, durationMs: Double, resultCount: Int) {
        let slow = durationMs > 16
        if slow {
            logger.warning("⚠️ \(label) durationMs=\(durationMs, format: .fixed(precision: 1)) navID=\(navID) resultCount=\(resultCount)")
        } else {
            logger.debug("\(label) durationMs=\(durationMs, format: .fixed(precision: 1)) navID=\(navID)")
        }
        record(kind: "compute.\(label)", navID: navID,
               detail: "ms=\(durationMs) count=\(resultCount) slow=\(slow ? 1 : 0)")
    }

    static func recordGesture(navID: UInt64, gestureCount: Int) {
        // Only log every 20th call to avoid buffer flooding
        if gestureCount % 20 == 0 {
            logger.debug("dragGesture n=\(gestureCount) navID=\(navID)")
            record(kind: "gesture", navID: navID, detail: "n=\(gestureCount)")
        }
    }

    static func recordSlowMainActor(label: String, durationMs: Double) {
        // Only log when >= 1 frame (16ms)
        guard durationMs >= 16 else { return }
        logger.warning("⚠️ slowMainActor \(label) ms=\(durationMs, format: .fixed(precision: 1))")
        record(kind: "slowMainActor.\(label)", detail: "ms=\(durationMs)")
    }
}
#endif
#endif
