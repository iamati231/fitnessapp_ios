import XCTest
@testable import DeltiqActivities

final class ReminderSchedulerCallQueueTests: XCTestCase {

    private actor Recorder {
        private(set) var order: [Int] = []
        func record(_ value: Int) { order.append(value) }
    }

    /// Einmaliges Start/Fertig-Signal zwischen Test und laufender Operation -
    /// ersetzt ein Sleep-basiertes "warte kurz, bis Operation 1 laeuft", das
    /// auf langsamen/ueberlasteten CI-Runnern flaky waere.
    private actor Signal {
        private var isSignaled = false
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            if isSignaled { return }
            await withCheckedContinuation { continuation = $0 }
        }

        func fire() {
            isSignaled = true
            continuation?.resume()
            continuation = nil
        }
    }

    /// Audit-Fund #250: Ohne Serialisierung konnte ein schnelles Settings-
    /// Doppel-Toggle zwei ueberlappende `ReminderScheduler`-Aufrufe
    /// interleaven lassen und einen System-Zustand hinterlassen, der nicht
    /// mehr zum zuletzt gesetzten Toggle passt. Dieser Test beweist
    /// deterministisch (ohne Sleep/Timing-Annahme), dass `CallQueue.run`
    /// eine zweite Operation erst startet, nachdem die erste tatsaechlich
    /// fertig ist - auch wenn beide Aufrufe ueberlappend abgesetzt werden.
    /// Die eigentliche `UserNotifications`-Zustandsmaschine (cancel-then-add)
    /// selbst bleibt wie der Rest dieses Moduls nur auf Codemagic-Mac
    /// pruefbar; diese Queue-Serialisierung ist der plattformunabhaengige,
    /// mechanische Kern des Fixes.
    func testRunServesOverlappingCallsInEnqueueOrder() async {
        let queue = ReminderScheduler.CallQueue()
        let recorder = Recorder()
        let started = Signal()
        let release = Signal()

        let first = Task {
            await queue.run {
                await started.fire()
                await release.wait()
                await recorder.record(1)
            }
        }

        // Wartet, bis Operation 1 tatsaechlich innerhalb der Queue laeuft -
        // das beweist, dass `tail` bereits auf Operation 1s Task zeigt,
        // BEVOR Operation 2 unten ueberhaupt angemeldet wird.
        await started.wait()

        let second = Task {
            await queue.run {
                await recorder.record(2)
            }
        }

        await release.fire()

        await first.value
        await second.value

        let order = await recorder.order
        XCTAssertEqual(
            order, [1, 2],
            "CallQueue muss ueberlappende Aufrufe in Enqueue-Reihenfolge serialisieren, nicht in Fertigstellungs-Reihenfolge"
        )
    }

    func testRunActuallyExecutesTheOperationBeforeReturning() async {
        let queue = ReminderScheduler.CallQueue()
        let recorder = Recorder()
        await queue.run { await recorder.record(1) }
        let order = await recorder.order
        XCTAssertEqual(order, [1], "run(_:) muss seine Operation vor der Rueckkehr vollstaendig ausgefuehrt haben")
    }
}
